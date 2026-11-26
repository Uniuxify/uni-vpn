import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../domain/health_probe.dart';
import 'active_config_file.dart';
import 'backend.dart';
import 'connection_health_io.dart';
import 'connection_monitor.dart';
import 'core_diagnostics.dart';
import 'private_config_directory.dart';
import 'process_shutdown_io.dart';
import 'tun_readiness_io.dart';
import 'xray_executable_io.dart';

class WindowsXrayBackend
    implements CancellableVpnBackend, CoreDiagnosticSource {
  WindowsXrayBackend({Future<Directory> Function()? supportDirectory})
    : _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _supportDirectory;
  @override
  final coreDiagnostics = CoreDiagnostics();
  Process? _process;
  ConnectionMonitor? _monitor;
  File? _configFile;
  Completer<void>? _startupCancellation;
  bool _ready = false;
  int? _earlyExitCode;
  final _unexpectedExits = StreamController<String>.broadcast();

  @override
  Stream<String> get unexpectedExits => _unexpectedExits.stream;

  Future<ActiveConfigFile> _activeConfig() async {
    final support = await _supportDirectory();
    await support.create(recursive: true);
    final protected = PrivateConfigDirectory(
      Directory('${support.path}${Platform.pathSeparator}private'),
      legacyFile: File(
        '${support.path}${Platform.pathSeparator}active-config.json',
      ),
    );
    return ActiveConfigFile(await protected.prepare());
  }

  @override
  Future<void> prepare() async {
    await (await _activeConfig()).removeStale();
  }

  Future<int> _reserveProbePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }

  @override
  Future<void> connect(
    Map<String, Object?> configuration, {
    Future<void> Function()? beforeNetworking,
  }) async {
    if (!Platform.isWindows) {
      throw StateError('This backend is available on Windows only.');
    }
    if (_process != null || _startupCancellation != null) {
      throw StateError('Xray is already running or starting.');
    }
    final cancellation = Completer<void>();
    _startupCancellation = cancellation;
    try {
      await _connect(configuration, cancellation, beforeNetworking);
    } finally {
      _startupCancellation = null;
    }
  }

  @override
  void cancelStartup() {
    final cancellation = _startupCancellation;
    if (cancellation != null && !cancellation.isCompleted) {
      cancellation.complete();
    }
  }

  Future<void> _connect(
    Map<String, Object?> configuration,
    Completer<void> cancellation,
    Future<void> Function()? beforeNetworking,
  ) async {
    void checkCancelled() {
      if (cancellation.isCompleted) throw StateError('Xray startup cancelled.');
    }

    Future<T> untilCancelled<T>(Future<T> operation) => Future.any([
      operation,
      cancellation.future.then<T>(
        (_) => throw StateError('Xray startup cancelled.'),
      ),
    ]);

    coreDiagnostics.startAttempt();
    await prepare();
    checkCancelled();
    _ready = false;
    _earlyExitCode = null;
    final executable = await findXrayExecutable(
      supportDirectory: _supportDirectory,
    );
    final probePort = await _reserveProbePort();
    final effectiveConfiguration = addHealthProbe(
      configuration,
      port: probePort,
    );
    final healthRule =
        (effectiveConfiguration['routing'] as Map<String, Object?>)['rules']
            as List<Map<String, Object?>>;
    final useVless = (healthRule.first['outboundTag'] as String).startsWith(
      'vless:',
    );
    final activeConfig = await _activeConfig();
    _configFile = activeConfig.file;
    final environment = {'XRAY_LOCATION_ASSET': executable.parent.path};
    try {
      await activeConfig.use(jsonEncode(effectiveConfiguration), (path) async {
        checkCancelled();
        final validation = await Process.run(
          executable.path,
          ['run', '-test', '-c', path],
          workingDirectory: executable.parent.path,
          environment: environment,
        );
        if (validation.exitCode != 0) {
          throw StateError('Xray rejected the generated configuration.');
        }
        checkCancelled();
        await beforeNetworking?.call();
        checkCancelled();
        final process = await Process.start(
          executable.path,
          ['run', '-c', path],
          workingDirectory: executable.parent.path,
          environment: environment,
        );
        _process = process;
        process.exitCode.then((code) {
          if (!identical(_process, process)) return;
          if (_ready) {
            _unexpectedExits.add(
              'Xray stopped unexpectedly (exit code $code). Routing is no longer active.',
            );
          } else {
            _earlyExitCode = code;
          }
        });
        unawaited(coreDiagnostics.consume(process.stdout));
        unawaited(coreDiagnostics.consume(process.stderr));
        final exitedEarly = await untilCancelled(
          Future.any<bool>([
            process.exitCode.then((_) => true),
            Future<bool>.delayed(const Duration(seconds: 2), () => false),
          ]),
        );
        if (exitedEarly) {
          throw StateError(
            'Xray stopped during startup. Check administrator rights and TUN availability.',
          );
        }
        await untilCancelled(
          checkConnectionHealth(probePort, useVless: useVless),
        );
        checkCancelled();
        await untilCancelled(WindowsTunReadiness().verify());
        checkCancelled();
        if (_earlyExitCode != null) {
          throw StateError('Xray stopped before connection became ready.');
        }
        _ready = true;
      });
      _configFile = null;
      checkCancelled();
      _monitor = ConnectionMonitor(
        probe: () async {
          await checkConnectionHealth(probePort, useVless: useVless);
          await WindowsTunReadiness().verify();
        },
        onFailure: () {
          if (_ready) {
            _unexpectedExits.add(
              'Connection health checks failed three times. Check the network before reconnecting.',
            );
          }
        },
      );
    } catch (_) {
      await disconnect();
      rethrow;
    }
  }

  @override
  Future<void> disconnect() async {
    _ready = false;
    await _monitor?.stop();
    _monitor = null;
    final process = _process;
    if (process != null) {
      await stopOwnedProcess(process, 'Xray');
      _process = null;
    }
    final configFile = _configFile;
    _configFile = null;
    if (configFile != null && await configFile.exists()) {
      await configFile.delete();
    }
  }
}

VpnBackend createBackend() => WindowsXrayBackend();
