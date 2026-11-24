import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../domain/health_probe.dart';
import 'active_config_file.dart';
import 'backend.dart';
import 'xray_installer.dart';

class WindowsXrayBackend implements VpnBackend {
  Process? _process;
  File? _configFile;
  bool _ready = false;
  int? _earlyExitCode;
  final _unexpectedExits = StreamController<String>.broadcast();

  @override
  Stream<String> get unexpectedExits => _unexpectedExits.stream;

  Future<ActiveConfigFile> _activeConfig() async {
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    return ActiveConfigFile(
      File('${support.path}${Platform.pathSeparator}active-config.json'),
    );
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

  Future<void> _checkProxy(int port) async {
    final client = HttpClient();
    client.findProxy = (_) => 'PROXY 127.0.0.1:$port';
    client.connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client
          .getUrl(Uri.parse('https://www.gstatic.com/generate_204'))
          .timeout(const Duration(seconds: 10));
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      await response.drain<void>();
      if (response.statusCode != 204) {
        throw StateError('VLESS health check returned an unexpected response.');
      }
    } catch (_) {
      throw StateError(
        'VLESS health check failed. Verify the profile and server.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<File> _findXray() async {
    final configured = Platform.environment['UNI_VPN_XRAY_PATH'];
    if (configured != null) {
      final executable = File(configured);
      if (await executable.exists()) return executable;
    }
    if (await createXrayInstaller().isInstalled()) {
      final support = await getApplicationSupportDirectory();
      return File(
        '${support.path}${Platform.pathSeparator}xray${Platform.pathSeparator}$xrayVersion${Platform.pathSeparator}xray.exe',
      );
    }
    final executable = File(
      '${Directory.current.path}${Platform.pathSeparator}runtime${Platform.pathSeparator}xray${Platform.pathSeparator}$xrayVersion${Platform.pathSeparator}xray.exe',
    );
    if (!await executable.exists()) {
      throw StateError(
        'Xray is missing. Install the verified core in Settings before connecting.',
      );
    }
    return executable;
  }

  @override
  Future<void> connect(Map<String, Object?> configuration) async {
    if (!Platform.isWindows) {
      throw StateError('This backend is available on Windows only.');
    }
    if (_process != null) throw StateError('Xray is already running.');
    await prepare();
    _ready = false;
    _earlyExitCode = null;
    final executable = await _findXray();
    final probePort = await _reserveProbePort();
    final effectiveConfiguration = addHealthProbe(
      configuration,
      port: probePort,
    );
    final activeConfig = await _activeConfig();
    _configFile = activeConfig.file;
    final environment = {'XRAY_LOCATION_ASSET': executable.parent.path};
    try {
      await activeConfig.use(jsonEncode(effectiveConfiguration), (path) async {
        final validation = await Process.run(executable.path, [
          'run',
          '-test',
          '-c',
          path,
        ], environment: environment);
        if (validation.exitCode != 0) {
          throw StateError('Xray rejected the generated configuration.');
        }
        final process = await Process.start(executable.path, [
          'run',
          '-c',
          path,
        ], environment: environment);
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
        process.stdout.drain<void>();
        process.stderr.drain<void>();
        final exitedEarly = await Future.any<bool>([
          process.exitCode.then((_) => true),
          Future<bool>.delayed(const Duration(seconds: 2), () => false),
        ]);
        if (exitedEarly) {
          throw StateError(
            'Xray stopped during startup. Check administrator rights and TUN availability.',
          );
        }
        await _checkProxy(probePort);
        if (_earlyExitCode != null) {
          throw StateError('Xray stopped before connection became ready.');
        }
        _ready = true;
      });
      _configFile = null;
    } catch (_) {
      await disconnect();
      rethrow;
    }
  }

  @override
  Future<void> disconnect() async {
    _ready = false;
    final process = _process;
    _process = null;
    if (process != null) {
      process.kill();
      await process.exitCode.timeout(
        const Duration(seconds: 3),
        onTimeout: () => -1,
      );
    }
    final configFile = _configFile;
    _configFile = null;
    if (configFile != null && await configFile.exists()) {
      await configFile.delete();
    }
  }
}

VpnBackend createBackend() => WindowsXrayBackend();
