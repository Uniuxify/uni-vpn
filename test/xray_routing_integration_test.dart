import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/core_diagnostics.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/standard_routing.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

Future<void> _waitForTcp(int port) async {
  for (var attempt = 0; attempt < 40; attempt++) {
    try {
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 100),
      );
      socket.destroy();
      return;
    } on SocketException {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
  fail('The local Xray TCP inbound did not start.');
}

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
      final diagnostics = CoreDiagnostics();
      addTearDown(diagnostics.dispose);
      diagnostics.trafficLog.setRecording(true);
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
            createPath(
              name: 'Zapret log probe',
              priority: 1,
              conditions: [
                const Condition(ConditionKind.domain, 'zapret.test'),
              ],
              exit: ExitKind.direct,
              zapret: true,
            ),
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
        unawaited(diagnostics.consume(process.stdout));
        process.stderr.drain<void>();
        await _waitForTcp(port);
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
        expect(await request('zapret.test'), isTrue);
        final routeLog = diagnostics.trafficLog;
        for (var i = 0; i < 20 && routeLog.entries.length < 3; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(
          routeLog.entries
              .where(
                (entry) =>
                    entry.destination == 'tcp:zapret.test:${target.port}',
              )
              .single
              .route,
          'Zapret → Direct',
        );
        expect(
          routeLog.entries
              .where(
                (entry) =>
                    entry.destination ==
                    'tcp:blocked.example.test:${target.port}',
              )
              .single
              .route,
          'Block',
        );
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
        expect(reached, 14);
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

  test(
    'Real Xray selects the Standard BitTorrent route for TCP and UDP',
    () async {
      final loopback = InternetAddress.loopbackIPv4;
      final tcpTarget = await ServerSocket.bind(loopback, 0);
      addTearDown(tcpTarget.close);
      final udpTarget = await RawDatagramSocket.bind(loopback, 0);
      addTearDown(udpTarget.close);
      const response = [0x5a];
      final accepted = <Socket>{};
      addTearDown(() {
        for (final socket in accepted) {
          socket.destroy();
        }
      });
      tcpTarget.listen((socket) {
        accepted.add(socket);
        socket.listen((_) {
          socket.add(response);
          unawaited(socket.close());
        }, onDone: () => accepted.remove(socket));
      });
      udpTarget.listen((event) {
        if (event != RawSocketEvent.read) return;
        final packet = udpTarget.receive();
        if (packet != null) {
          udpTarget.send(response, packet.address, packet.port);
        }
      });

      final reserved = await ServerSocket.bind(loopback, 0);
      final tcpPort = reserved.port;
      await reserved.close();
      final reservedUdp = await RawDatagramSocket.bind(loopback, 0);
      final udpPort = reservedUdp.port;
      reservedUdp.close();
      final bitTorrent = standardRoutingPolicy().paths.singleWhere(
        (path) => path.id == 'standard-bittorrent',
      );
      final config = compileXrayConfig(
        RoutingPolicy(paths: [bitTorrent], defaultExit: ExitKind.block),
        [],
      );
      final sniffing =
          (config['inbounds'] as List<Map<String, Object?>>).single['sniffing'];
      config['inbounds'] = [
        for (final (network, port, targetPort) in [
          ('tcp', tcpPort, tcpTarget.port),
          ('udp', udpPort, udpTarget.port),
        ])
          {
            'listen': loopback.address,
            'port': port,
            'protocol': 'dokodemo-door',
            'settings': {
              'address': loopback.address,
              'port': targetPort,
              'network': network,
            },
            'sniffing': sniffing,
          },
      ];
      final root = await Directory.systemTemp.createTemp('uni-vpn-bittorrent-');
      addTearDown(() => root.delete(recursive: true));
      final file = File('${root.path}/config.json');
      await file.writeAsString(jsonEncode(config));
      final process = await Process.start(
        executable.path,
        ['run', '-c', file.path],
        environment: {'XRAY_LOCATION_ASSET': executable.parent.path},
      );
      addTearDown(() async {
        process.kill();
        await process.exitCode.timeout(const Duration(seconds: 3));
      });
      process.stdout.drain<void>();
      process.stderr.drain<void>();
      await _waitForTcp(tcpPort);

      Future<List<int>> viaTcp(List<int> payload) async {
        final socket = await Socket.connect(loopback, tcpPort);
        try {
          socket.add(payload);
          return await socket.first.timeout(const Duration(seconds: 2));
        } on StateError {
          return [];
        } on SocketException {
          return [];
        } on TimeoutException {
          return [];
        } finally {
          socket.destroy();
        }
      }

      Future<List<int>> viaUdp(List<int> payload) async {
        final socket = await RawDatagramSocket.bind(loopback, 0);
        try {
          final next = socket
              .where((event) => event == RawSocketEvent.read)
              .map((_) => socket.receive())
              .where((packet) => packet != null)
              .cast<Datagram>()
              .first;
          socket.send(payload, loopback, udpPort);
          return (await next.timeout(const Duration(seconds: 2))).data;
        } on TimeoutException {
          return [];
        } finally {
          socket.close();
        }
      }

      final handshake = [
        19,
        ...ascii.encode('BitTorrent protocol'),
        ...List.filled(48, 0),
      ];
      final utpSyn = [0x41, ...List.filled(19, 0)];
      expect(
        {'TCP': await viaTcp(handshake), 'uTP': await viaUdp(utpSyn)},
        {'TCP': response, 'uTP': response},
      );
      expect(await viaTcp([0, ...handshake.skip(1)]), isEmpty);
      expect(await viaUdp([0, ...utpSyn.skip(1)]), isEmpty);
    },
    skip: !Platform.isWindows || !executable.existsSync(),
  );
}
