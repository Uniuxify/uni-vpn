import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/core_diagnostics.dart';
import 'package:uni_vpn_client/domain/core_diagnostic.dart';
import 'package:uni_vpn_client/domain/health_probe.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/profile.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

Future<int> _port() async {
  final socket = await ServerSocket.bind('127.0.0.1', 0);
  final port = socket.port;
  await socket.close();
  return port;
}

void main() {
  final executable = File('runtime/xray/v26.10.31/xray.exe').absolute;
  test(
    'Real Xray connection refusal reaches safe diagnostics through its output',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'uni-vpn-core-diagnostics-',
      );
      final diagnostics = CoreDiagnostics();
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 2);
      Process? process;
      Future<void>? drains;
      try {
        final profile = parseVlessUri(
          'vless://123e4567-e89b-12d3-a456-426614174000@127.0.0.1:${await _port()}?security=reality&sni=example.com&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=abcd&type=tcp&flow=xtls-rprx-vision',
        );
        final port = await _port();
        final config = addHealthProbe(
          compileXrayConfig(
            const RoutingPolicy().withDefaultExit(
              ExitKind.vless,
              profileId: profile.id,
            ),
            [profile],
          ),
          port: port,
        );
        config['inbounds'] = [(config['inbounds'] as List).last];
        final file = File('${root.path}/config.json');
        await file.writeAsString(jsonEncode(config));
        process = await Process.start(executable.path, [
          'run',
          '-c',
          file.path,
        ]);
        drains = Future.wait([
          diagnostics.consume(process.stdout),
          diagnostics.consume(process.stderr),
        ]).then((_) {});
        var ready = false;
        for (var i = 0; i < 50; i++) {
          try {
            final socket = await Socket.connect(
              '127.0.0.1',
              port,
              timeout: const Duration(milliseconds: 100),
            );
            socket.destroy();
            ready = true;
            break;
          } on SocketException {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }
        expect(ready, isTrue, reason: 'Local Xray HTTP inbound must start.');
        client.findProxy = (_) => 'PROXY 127.0.0.1:$port';
        try {
          final request = await client.getUrl(
            Uri.parse('http://example.test/'),
          );
          final response = await request.close().timeout(
            const Duration(seconds: 10),
          );
          await response.drain<void>();
        } catch (_) {
          // The deliberately unused VLESS port must refuse this connection.
        }
        for (var i = 0; i < 20 && diagnostics.entries.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(
          diagnostics.entries.map((entry) => entry.issue),
          contains(CoreIssue.connectionRefused),
        );
      } finally {
        client.close(force: true);
        process?.kill();
        if (process != null) {
          await process.exitCode.timeout(const Duration(seconds: 3));
        }
        if (drains != null) await drains.timeout(const Duration(seconds: 3));
        diagnostics.dispose();
        await root.delete(recursive: true);
      }
    },
    skip: !Platform.isWindows || !executable.existsSync(),
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
