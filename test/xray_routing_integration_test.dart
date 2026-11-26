import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

void main() {
  final executable = File('runtime/xray/v26.10.31/xray.exe').absolute;
  final curl = File('${Platform.environment['SystemRoot']}/System32/curl.exe');
  test(
    'Real Xray enforces list order and hostname, IP, and process alternatives',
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
            path('Allow by domain or IP', 20, [
              const Condition(ConditionKind.domain, 'either.test'),
              const Condition(ConditionKind.cidr, '198.51.100.0/24'),
            ], ExitKind.direct),
            path('Block by domain or IP', 25, [
              const Condition(
                ConditionKind.domain,
                'domain-only.block-probe.test',
              ),
              const Condition(ConditionKind.ip, '203.0.113.44'),
            ], ExitKind.block),
            path('Permit the remaining block probes', 30, [
              const Condition(ConditionKind.domainSuffix, 'block-probe.test'),
            ], ExitKind.direct),
            path('Either category', 40, [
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
            path('Allow by domain or IPv6 network', 70, [
              const Condition(ConditionKind.domain, 'either-v6.test'),
              const Condition(ConditionKind.cidr, '2001:db8::/32'),
            ], ExitKind.direct),
            path('Allow one IPv6 address', 80, [
              const Condition(ConditionKind.ip, '2001:db9::5'),
            ], ExitKind.direct),
            path('Allow the probe process', 90, [
              const Condition(ConditionKind.process, 'UniVpnRouteProbe.exe'),
              const Condition(ConditionKind.process, 'curl.exe'),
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
              'default.test',
              'doubleclick.net',
              'ad.doubleclick.net',
              'process-control.test',
            ])
              name: '127.0.0.1',
            'blocked.example.test': '198.51.100.2',
            'either.test': '192.0.2.1',
            'address-only.test': '198.51.100.1',
            'domain-only.block-probe.test': '203.0.113.45',
            'address-only.block-probe.test': '203.0.113.44',
            'unmatched.block-probe.test': '203.0.113.45',
            'yandex.ru': '5.255.255.70',
            'mail.ru': '192.0.2.1',
            'outside.test': '5.255.255.70',
            'either-v6.test': '2001:db9::1',
            'address-v6.test': '2001:db8:1234::1',
            'unmatched-v6.test': '2001:db9::2',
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
          await request('either.test'),
          isTrue,
          reason: 'A match on the domain is sufficient.',
        );
        expect(
          await request('address-only.test'),
          isTrue,
          reason: 'A match on the resolved IP is sufficient.',
        );
        expect(
          await request('domain-only.block-probe.test'),
          isFalse,
          reason: 'Block must match the domain on an unrelated IP.',
        );
        expect(
          await request('address-only.block-probe.test'),
          isFalse,
          reason: 'Block must match the IP under a different hostname.',
        );
        expect(
          await request('unmatched.block-probe.test'),
          isTrue,
          reason: 'Traffic that matches neither Block condition must reach the later Direct path.',
        );
        expect(
          await request('yandex.ru'),
          isTrue,
          reason: 'A destination matching both alternatives is accepted.',
        );
        expect(
          await request('mail.ru'),
          isTrue,
          reason: 'Geosite can match alone.',
        );
        expect(
          await request('outside.test'),
          isTrue,
          reason: 'GeoIP can match alone.',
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
        expect(
          await request('either-v6.test'),
          isTrue,
          reason: 'The explicit domain must match outside the IPv6 network.',
        );
        expect(
          await request('address-v6.test'),
          isTrue,
          reason: 'The IPv6 network must match a different hostname.',
        );
        expect(
          await request('unmatched-v6.test'),
          isFalse,
          reason: 'Neither alternative matches this IPv6 destination.',
        );
        expect(
          await request('[2001:0db9:0:0:0:0:0:5]'),
          isTrue,
          reason:
              'Equivalent IPv6 address spellings must select the same route.',
        );
        expect(await request('[2001:db9::6]'), isFalse);
        expect(
          await request('process-control.test'),
          isFalse,
          reason: 'The different executable must use the Block fallback.',
        );
        final alternate = await curl.copy('${root.path}/UniVpnRouteProbe.exe');
        Future<ProcessResult> requestFrom(File client) =>
            Process.run(client.path, [
              '--disable',
              '--silent',
              '--fail',
              '--max-time',
              '5',
              '--noproxy',
              '',
              '--proxy',
              'http://127.0.0.1:$port',
              '--output',
              'NUL',
              '--write-out',
              '%{http_code}',
              'http://process-control.test:${target.port}/probe',
            ]);
        for (final client in [curl, alternate]) {
          final probe = await requestFrom(client);
          expect(
            probe.exitCode,
            0,
            reason: 'Both named process alternatives must match.',
          );
          expect(probe.stdout, '204');
        }
        expect(reached, 13);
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
