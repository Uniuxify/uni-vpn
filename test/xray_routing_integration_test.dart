import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

List<int> _field(int number, List<int> bytes) => [
  number * 8 + 2,
  bytes.length,
  ...bytes,
];

void main() {
  final executable = File('runtime/xray/v26.10.31/xray.exe').absolute;
  test(
    'Real Xray enforces Direct Block priority and domain-IP category AND',
    () async {
      final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var reached = 0;
      target.listen((request) async {
        reached++;
        request.response.statusCode = 204;
        await request.response.close();
      });
      final reserved = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = reserved.port;
      await reserved.close();
      final root = await Directory.systemTemp.createTemp('uni-vpn-routing-');
      Process? process;
      try {
        await File('${root.path}/geosite.dat').writeAsBytes(
          _field(1, [
            ..._field(1, 'TEST'.codeUnits),
            ..._field(2, [8, 3, ..._field(2, 'geo.test'.codeUnits)]),
          ]),
        );
        await File('${root.path}/geoip.dat').writeAsBytes(
          _field(1, [
            ..._field(1, 'TEST'.codeUnits),
            ..._field(2, [
              ..._field(1, [127, 0, 0, 0]),
              16,
              8,
            ]),
          ]),
        );
        RoutePath path(
          String name,
          int priority,
          List<Condition> conditions,
          ExitKind exit,
        ) => createPath(
          name: name,
          conditions: conditions,
          exit: exit,
          priority: priority,
        );
        final policy = RoutingPolicy(
          defaultExit: ExitKind.block,
          paths: [
            path('Explicit allow', 0, [
              const Condition(ConditionKind.domain, 'allowed.example.test'),
            ], ExitKind.direct),
            path('Broad block', 10, [
              const Condition(ConditionKind.domainSuffix, 'example.test'),
            ], ExitKind.block),
            path('AND allow', 20, [
              const Condition(ConditionKind.domain, 'and.test'),
              const Condition(ConditionKind.cidr, '127.0.0.0/8'),
            ], ExitKind.direct),
            path('AND reject', 30, [
              const Condition(ConditionKind.domain, 'reject.test'),
              const Condition(ConditionKind.cidr, '192.0.2.0/24'),
            ], ExitKind.direct),
            path('Category AND', 40, [
              const Condition(ConditionKind.geosite, 'test'),
              const Condition(ConditionKind.geoip, 'test'),
            ], ExitKind.direct),
          ],
        );
        final config = compileXrayConfig(policy, []);
        // Replace only capture/transport fixtures; keep compiled routing untouched.
        config['inbounds'] = [
          {
            'listen': '127.0.0.1',
            'port': port,
            'protocol': 'http',
            'settings': <String, Object?>{},
          },
        ];
        config['dns'] = {
          'hosts': {
            for (final name in [
              'allowed.example.test',
              'blocked.example.test',
              'and.test',
              'reject.test',
              'geo.test',
              'default.test',
            ])
              name: '127.0.0.1',
          },
          'servers': <String>[],
        };
        (config['outbounds'] as List<Map<String, Object?>>).first['settings'] =
            {'domainStrategy': 'UseIP'};
        final file = File('${root.path}/config.json');
        await file.writeAsString(jsonEncode(config));
        process = await Process.start(
          executable.path,
          ['run', '-c', file.path],
          environment: {'XRAY_LOCATION_ASSET': root.path},
        );
        process.stdout.drain<void>();
        process.stderr.drain<void>();
        var ready = false;
        for (var attempt = 0; attempt < 40; attempt++) {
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
        Future<bool> request(String name) async {
          final client = HttpClient()
            ..connectionTimeout = const Duration(seconds: 2);
          client.findProxy = (_) => 'PROXY 127.0.0.1:$port';
          try {
            final request = await client
                .getUrl(Uri.parse('http://$name:${target.port}/probe'))
                .timeout(const Duration(seconds: 2));
            final response = await request.close().timeout(
              const Duration(seconds: 2),
            );
            await response.drain<void>().timeout(const Duration(seconds: 2));
            return response.statusCode == 204;
          } catch (_) {
            return false;
          } finally {
            client.close(force: true);
          }
        }

        expect(
          await request('allowed.example.test'),
          isTrue,
          reason: 'Explicit allow must precede broad block.',
        );
        expect(await request('blocked.example.test'), isFalse);
        expect(
          await request('and.test'),
          isTrue,
          reason: 'Domain destination must resolve before the IP AND rule.',
        );
        expect(
          await request('reject.test'),
          isFalse,
          reason: 'Matching domain alone must not satisfy AND.',
        );
        expect(
          await request('geo.test'),
          isTrue,
          reason: 'Both geosite and resolved geoip must match.',
        );
        expect(await request('default.test'), isFalse);
        expect(reached, 3);
      } finally {
        process?.kill();
        if (process != null) {
          await process.exitCode.timeout(const Duration(seconds: 3));
        }
        await target.close(force: true);
        await root.delete(recursive: true);
      }
    },
    skip: !Platform.isWindows || !executable.existsSync(),
    timeout: const Timeout(Duration(seconds: 40)),
  );
}
