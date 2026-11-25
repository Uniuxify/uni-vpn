import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/connection_health_io.dart';
import 'package:uni_vpn_client/domain/health_probe.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

Future<int> _availablePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

Future<void> _waitForProxy(int port) async {
  for (var attempt = 0; attempt < 40; attempt++) {
    try {
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 300),
      );
      socket.destroy();
      return;
    } on SocketException {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
  throw StateError('Xray local health proxy did not open.');
}

void main() {
  final executable = File('runtime/xray/v26.10.31/xray.exe');
  test('direct health cannot succeed without the local Xray proxy', () async {
    await expectLater(
      checkConnectionHealth(1, useVless: false),
      throwsStateError,
    );
  });

  test(
    'direct-only policy passes a local Xray health check without TUN or VPS',
    () async {
      final port = await _availablePort();
      final config = addHealthProbe(
        compileXrayConfig(const RoutingPolicy(), []),
        port: port,
      );
      config['inbounds'] = [
        (config['inbounds'] as List<Map<String, Object?>>).last,
      ];
      final directory = await Directory.systemTemp.createTemp(
        'uni-vpn-direct-health-',
      );
      final file = File(
        '${directory.path}${Platform.pathSeparator}config.json',
      );
      Process? process;
      try {
        await file.writeAsString(jsonEncode(config), flush: true);
        process = await Process.start(
          executable.absolute.path,
          ['run', '-c', file.path],
          environment: {'XRAY_LOCATION_ASSET': executable.absolute.parent.path},
        );
        process.stdout.drain<void>();
        process.stderr.drain<void>();
        await _waitForProxy(port);
        await checkConnectionHealth(port, useVless: false);
      } finally {
        process?.kill();
        if (process != null) await process.exitCode;
        if (await file.exists()) await file.delete();
        await directory.delete();
      }
    },
    skip: !Platform.isWindows || !executable.existsSync(),
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
