import 'dart:async';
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

  for (final sendHeaders in [true, false]) {
    test(
      'Direct health closes a proxy with ${sendHeaders ? 'an incomplete error body' : 'no response headers'}',
      () async {
        final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final requested = Completer<void>();
        final disconnected = Completer<void>();
        Socket? connection;
        final subscription = proxy.listen((peer) {
          connection = peer;
          peer.listen(
            (_) {
              if (requested.isCompleted) return;
              requested.complete();
              if (sendHeaders) {
                peer.write(
                  'HTTP/1.1 200 OK\r\nContent-Length: 100\r\n'
                  'Connection: keep-alive\r\n\r\nincomplete',
                );
              }
            },
            onDone: () {
              if (!disconnected.isCompleted) disconnected.complete();
            },
            onError: (Object _) {
              if (!disconnected.isCompleted) disconnected.complete();
            },
          );
        });
        try {
          await expectLater(
            checkConnectionHealth(
              proxy.port,
              useVless: false,
              timeout: sendHeaders
                  ? const Duration(seconds: 10)
                  : const Duration(milliseconds: 300),
            ).timeout(const Duration(seconds: 3)),
            throwsA(
              isA<StateError>().having(
                (error) => error.message,
                'message',
                'Local direct health check failed. Verify Xray startup.',
              ),
            ),
          );
          expect(requested.isCompleted, isTrue);
          await disconnected.future.timeout(const Duration(seconds: 2));
        } finally {
          connection?.destroy();
          await subscription.cancel();
          await proxy.close();
        }
      },
    );
  }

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
