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

typedef XrayProcessStarter = Future<Process> Function(
  File executable,
  List<String> arguments,
);

class WindowsXrayBackend
    implements CancellableVpnBackend, CoreDiagnosticSource {
  WindowsXrayBackend({
    Future<Directory> Function()? supportDirectory,
    XrayProcessStarter? startProcess,
    WindowsTunReadiness? tunReadiness,
    this._healthTicks,
    this._validationTimeout = const Duration(seconds: 15),
  }) : _supportDirectory = supportDirectory ?? getApplicationSupportDirectory,
       _startProcess = startProcess ?? _startXray,
       _tunReadiness = tunReadiness ?? WindowsTunReadiness();

  final Future<Directory> Function() _supportDirectory;
  final XrayProcessStarter _startProcess;
  final WindowsTunReadiness _tunReadiness;
  final Stream<void>? _healthTicks;
  final Duration _validationTimeout;
  @override
  final coreDiagnostics = CoreDiagnostics();
  Process? _process;
  Process? _routeQuery;
  ConnectionMonitor? _monitor;
  ({Completer<void> cancel, Future<void> finished})? _healthRouteCheck;
  ActiveConfigFile? _configFile;
  Completer<void>? _startupCancellation;
  bool _ready = false;
  int? _earlyExitCode;
  final _unexpectedExits = StreamController<String>.broadcast();

  @override
  Stream<String> get unexpectedExits => _unexpectedExits.stream;

  static Future<Process> _startXray(File executable, List<String> arguments) =>
      Process.start(
        executable.path,
        arguments,
        workingDirectory: executable.parent.path,
        environment: {'XRAY_LOCATION_ASSET': executable.parent.path},
      );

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
    if (_process != null ||
        _routeQuery != null ||
        _startupCancellation != null) {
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
    _configFile = activeConfig;
    try {
      await activeConfig.write(jsonEncode(effectiveConfiguration));
      final path = activeConfig.file.path;
      checkCancelled();
      final validation = await _startProcess(executable, [
        'run',
        '-test',
        '-c',
        path,
      ]);
      _process = validation;
      unawaited(coreDiagnostics.consume(validation.stdout));
      unawaited(coreDiagnostics.consume(validation.stderr));
      final validationCode = await untilCancelled(validation.exitCode).timeout(
        _validationTimeout,
        onTimeout: () => throw StateError(
          'Xray configuration validation timed out. Retry Connect.',
        ),
      );
      _process = null;
      if (validationCode != 0) {
        throw StateError('Xray rejected the generated configuration.');
      }
      checkCancelled();
      await beforeNetworking?.call();
      checkCancelled();
      final process = await _startProcess(executable, ['run', '-c', path]);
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
      await _tunReadiness.verify(
        cancellation: cancellation,
        trackQuery: (process) => _routeQuery = process,
      );
      checkCancelled();
      if (_earlyExitCode != null) {
        throw StateError('Xray stopped before connection became ready.');
      }
      _ready = true;
      await activeConfig.removeStale();
      _configFile = null;
      checkCancelled();
      late final ConnectionMonitor monitor;
      monitor = ConnectionMonitor(
        ticks: _healthTicks,
        probe: () async {
          await checkConnectionHealth(probePort, useVless: useVless);
          if (!identical(_monitor, monitor)) return;
          if (_routeQuery != null) {
            throw StateError(
              'The previous Windows route check is still running.',
            );
          }
          final cancel = Completer<void>();
          final finished = _tunReadiness.verify(
            cancellation: cancel,
            trackQuery: (process) => _routeQuery = process,
          );
          _healthRouteCheck = (cancel: cancel, finished: finished);
          try {
            await finished;
          } finally {
            _healthRouteCheck = null;
          }
        },
        onFailure: () {
          if (_ready) {
            _unexpectedExits.add(
              'Connection health checks failed three times. Check the network before reconnecting.',
            );
          }
        },
      );
      _monitor = monitor;
    } catch (startupError) {
      try {
        await disconnect();
      } catch (cleanupError) {
        throw StateError('$startupError\nCleanup failed: $cleanupError');
      }
      rethrow;
    }
  }

  @override
  Future<void> disconnect() async {
    _ready = false;
    final monitor = _monitor;
    _monitor = null;
    final healthCheck = _healthRouteCheck;
    if (healthCheck != null && !healthCheck.cancel.isCompleted) {
      healthCheck.cancel.complete();
    }
    await monitor?.stop();
    if (healthCheck != null) {
      try {
        await healthCheck.finished;
      } catch (_) {
        // A query that failed to stop remains tracked for the retry below.
      }
    }
    final process = _process;
    if (process != null) {
      await stopOwnedProcess(process, 'Xray');
      _process = null;
    }
    final routeQuery = _routeQuery;
    if (routeQuery != null) {
      await stopOwnedProcess(routeQuery, 'Windows route check');
      _routeQuery = null;
    }
    await _configFile?.removeStale();
    _configFile = null;
  }
}

VpnBackend createBackend() => Platform.isAndroid
    ? const PreviewBackend('The Android VPN tunnel is not available yet.')
    : WindowsXrayBackend();
