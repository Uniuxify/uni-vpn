import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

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
              const Condition(ConditionKind.geosite, 'category-ru'),
              const Condition(ConditionKind.geoip, 'ru'),
            ], ExitKind.direct),
            path('Explicit advertising exception', 45, [
              const Condition(ConditionKind.domain, 'ad.doubleclick.net'),
            ], ExitKind.direct),
            path('Advertising category', 50, [
              const Condition(ConditionKind.geosite, 'category-ads-all'),
            ], ExitKind.block),
            path('Advertising fallback control', 60, [
              const Condition(ConditionKind.domainSuffix, 'doubleclick.net'),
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
              'default.test',
              'doubleclick.net',
              'ad.doubleclick.net',
            ])
              name: '127.0.0.1',
            'yandex.ru': '5.255.255.70',
            'mail.ru': '192.0.2.1',
            'outside.test': '5.255.255.70',
          },
          'servers': ['127.0.0.1'],
        };
        (config['outbounds'] as List<Map<String, Object?>>).first['settings'] =
            {'redirect': '127.0.0.1:${target.port}'};
        final file = File('${root.path}/config.json');
        await file.writeAsString(jsonEncode(config));
        process = await Process.start(
          executable.path,
          ['run', '-c', file.path],
          environment: {'XRAY_LOCATION_ASSET': executable.parent.path},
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
          await request('yandex.ru'),
          isTrue,
          reason: 'Both geosite and resolved geoip must match.',
        );
        expect(
          await request('mail.ru'),
          isFalse,
          reason: 'The RU domain needs a matching IP.',
        );
        expect(
          await request('outside.test'),
          isFalse,
          reason: 'The RU IP needs a matching domain.',
        );
        expect(
          await request('doubleclick.net'),
          isFalse,
          reason: 'The advertising category must win over the Direct fallback.',
        );
        expect(
          await request('ad.doubleclick.net'),
          isTrue,
          reason: 'The earlier explicit exception must win over the advertising category.',
        );
        expect(await request('default.test'), isFalse);
        expect(reached, 4);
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
