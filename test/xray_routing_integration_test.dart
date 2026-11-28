import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/core_diagnostics.dart';
import 'package:uni_vpn_client/application/geodata_loader_io.dart';
import 'package:uni_vpn_client/application/xray_executable_io.dart';
import 'package:uni_vpn_client/application/xray_installer.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/route_inspector.dart';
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
  final pinned = File('runtime/xray/$xrayVersion/xray.exe').absolute;
  final compare = Platform.environment.containsKey('UNI_VPN_XRAY_PATH');
  final skip = !Platform.isWindows || (!compare && !pinned.existsSync());
  late File executable;
  setUp(() async {
    executable = compare ? await findXrayExecutable() : pinned;
    // Keep the same rule data when changing only the core executable.
    expect(File('${pinned.parent.path}/geosite.dat').existsSync(), isTrue);
    expect(File('${pinned.parent.path}/geoip.dat').existsSync(), isTrue);
  });
  final environment = {'XRAY_LOCATION_ASSET': pinned.parent.path};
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
              const Condition(ConditionKind.domain, ' ALLOWED.example.test '),
            ], ExitKind.direct),
            path('Broad block', 10, [
              const Condition(ConditionKind.domainSuffix, 'example.test'),
            ], ExitKind.block),
            path('Allow by domain or IP', 20, [
              const Condition(ConditionKind.domain, 'either.test'),
              const Condition(ConditionKind.cidr, ' 198.051.100.0/0x18 '),
            ], ExitKind.direct),
            path('Block by domain or IP', 25, [
              const Condition(
                ConditionKind.domain,
                'domain-only.block-probe.test',
              ),
              const Condition(ConditionKind.ip, '203.000.113.44'),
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
              const Condition(ConditionKind.process, ' UniVpnRouteProbe.exe '),
              const Condition(ConditionKind.process, 'curl.exe'),
            ], ExitKind.direct),
          ],
        );
        final config = compileXrayConfig(policy, []);
        final file = File('${root.path}/config.json');
        await file.writeAsString(jsonEncode(config));
        final validation = await Process.run(executable.path, [
          'run',
          '-test',
          '-c',
          file.path,
        ], environment: environment);
        expect(
          validation.exitCode,
          0,
          reason:
              'The core must accept the generated Windows TUN configuration.',
        );
        // Replace only capture/transport fixtures; keep compiled routing untouched.
        config['inbounds'] = [
          {
            'listen': '127.0.0.1',
            'port': port,
            'protocol': 'http',
            'settings': <String, Object?>{},
          },
        ];
        final hosts = <String, String>{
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
        };
        config['dns'] = {
          'hosts': hosts,
          'servers': ['127.0.0.1'],
        };
        (config['outbounds'] as List<Map<String, Object?>>).first['settings'] =
            {'redirect': '127.0.0.1:${target.port}'};
        await file.writeAsString(jsonEncode(config));
        process = await Process.start(executable.path, [
          'run',
          '-c',
          file.path,
        ], environment: environment);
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

        final data = await WindowsGeoDataLoader(
          selectCore: () async => (executable: pinned, comparison: false),
        ).load(policy);
        Future<void> compareInspection(String host, String pathName) async {
          final route = inspectRoute(
            policy,
            domain: host,
            ip: hosts[host],
            categoryMatch: data.match,
          );
          expect(
            route.conclusive,
            isTrue,
            reason: 'Inspection must resolve $host.',
          );
          final winner = route.winner;
          expect(
            winner?.name,
            pathName,
            reason: 'Inspect the winning path for $host.',
          );
          expect(
            await request(host),
            analyzePath(winner!).exit.exit == ExitKind.direct,
            reason: 'The core and inspector must agree for $host.',
          );
        }

        await compareInspection('allowed.example.test', 'Explicit allow');
        await compareInspection('blocked.example.test', 'Broad block');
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
        await compareInspection('either.test', 'Allow by domain or IP');
        await compareInspection('address-only.test', 'Allow by domain or IP');
        await compareInspection(
          'domain-only.block-probe.test',
          'Block by domain or IP',
        );
        await compareInspection(
          'address-only.block-probe.test',
          'Block by domain or IP',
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
        await compareInspection('mail.ru', 'Either category');
        await compareInspection('outside.test', 'Either category');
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
    skip: skip,
    timeout: const Timeout(Duration(seconds: 40)),
  );

  test(
    'Real Xray logs separate routes for Discord TLS and address-only UDP',
    () async {
      final loopback = InternetAddress.loopbackIPv4;
      final target = await ServerSocket.bind(loopback, 0);
      addTearDown(target.close);
      final udpTarget = await RawDatagramSocket.bind(loopback, 0);
      addTearDown(udpTarget.close);
      udpTarget.listen((event) {
        if (event != RawSocketEvent.read) return;
        final packet = udpTarget.receive();
        if (packet != null) {
          udpTarget.send(packet.data, packet.address, packet.port);
        }
      });
      final received = <List<int>>[];
      target.listen((socket) {
        socket.listen((data) {
          received.add(data);
          // This fixture only observes the ClientHello.
          socket.destroy();
        }, onDone: socket.destroy);
      });
      final reserved = await ServerSocket.bind(loopback, 0);
      final port = reserved.port;
      await reserved.close();
      final reservedUdp = await RawDatagramSocket.bind(loopback, 0);
      final udpPort = reservedUdp.port;
      reservedUdp.close();
      final discord = standardRoutingPolicy().paths.singleWhere(
        (path) => path.id == 'standard-discord',
      );
      final config = compileXrayConfig(
        RoutingPolicy(
          paths: [
            discord,
            createPath(
              name: 'Unrelated TLS control',
              priority: 900,
              conditions: [
                const Condition(ConditionKind.domain, 'unrelated.test'),
              ],
              exit: ExitKind.block,
            ),
          ],
          defaultExit: ExitKind.direct,
        ),
        [],
      );
      const voiceHost = 'voice-probe.discord.media';
      // If route-only sniffing regresses, keep the attempted dial on loopback.
      config['dns'] = {
        'hosts': {voiceHost: '127.0.0.2'},
        'servers': [loopback.address],
      };
      (config['outbounds'] as List<Map<String, Object?>>).first['settings'] = {
        'domainStrategy': 'UseIPv4',
      };
      final sniffing =
          (config['inbounds'] as List<Map<String, Object?>>).single['sniffing'];
      config['inbounds'] = [
        for (final (network, inboundPort, destinationPort) in [
          ('tcp', port, target.port),
          ('udp', udpPort, udpTarget.port),
        ])
          {
            'listen': loopback.address,
            'port': inboundPort,
            'protocol': 'dokodemo-door',
            'settings': {
              'address': loopback.address,
              'port': destinationPort,
              'network': network,
            },
            'sniffing': sniffing,
          },
      ];
      final root = await Directory.systemTemp.createTemp(
        'uni-vpn-voice-route-',
      );
      addTearDown(() => root.delete(recursive: true));
      final file = File.fromUri(root.uri.resolve('config.json'));
      await file.writeAsString(jsonEncode(config));
      final diagnostics = CoreDiagnostics();
      addTearDown(diagnostics.dispose);
      final log = diagnostics.trafficLog..setRecording(true);
      final process = await Process.start(executable.path, [
        'run',
        '-c',
        file.path,
      ], environment: environment);
      addTearDown(() async {
        process.kill();
        await process.exitCode.timeout(const Duration(seconds: 3));
      });
      unawaited(diagnostics.consume(process.stdout));
      process.stderr.drain<void>();
      await _waitForTcp(port);

      Future<void> sendClientHello(String sni) async {
        final socket = await Socket.connect(loopback, port);
        try {
          final tls = await SecureSocket.secure(
            socket,
            host: sni,
          ).timeout(const Duration(seconds: 3));
          tls.destroy();
          fail('The raw TCP target must never complete a TLS handshake.');
        } on HandshakeException {
          // Both the target and Blackhole close without negotiating TLS.
        } finally {
          socket.destroy();
        }
      }

      await sendClientHello('unrelated.test');
      expect(received, isEmpty, reason: 'The unrelated SNI must use Block.');
      await sendClientHello(voiceHost);
      expect(received, hasLength(1), reason: 'Discord SNI must select Direct.');
      expect(received.single.first, 0x16, reason: 'TLS handshake record');

      final udpClient = await RawDatagramSocket.bind(loopback, 0);
      addTearDown(udpClient.close);
      final reply = udpClient
          .where((event) => event == RawSocketEvent.read)
          .map((_) => udpClient.receive())
          .where((packet) => packet != null)
          .first;
      const payload = [0x56, 0x4f, 0x49, 0x43, 0x45];
      expect(udpClient.send(payload, loopback, udpPort), payload.length);
      expect((await reply.timeout(const Duration(seconds: 3)))?.data, payload);

      final voiceDecisions = <String, String>{
        'tcp:$voiceHost:${target.port}': 'Zapret → Direct',
        'udp:${loopback.address}:${udpTarget.port}': 'Direct',
        'tcp:unrelated.test:${target.port}': 'Block',
      };
      Map<String, String> observedDecisions() => {
        for (final entry in log.entries)
          if (voiceDecisions.containsKey(entry.destination))
            entry.destination: entry.route,
      };
      final observed = Completer<void>();
      void observe() {
        if (!observed.isCompleted &&
            observedDecisions().length == voiceDecisions.length) {
          observed.complete();
        }
      }

      log.addListener(observe);
      try {
        observe();
        await observed.future.timeout(
          const Duration(seconds: 2),
          onTimeout: () =>
              fail('Missing voice decisions. Got ${observedDecisions()}'),
        );
      } finally {
        log.removeListener(observe);
      }
      expect(observedDecisions(), voiceDecisions);
    },
    skip: skip,
  );

  test('Real Xray selects a UDP route by Windows process name', () async {
    final local = InternetAddress.loopbackIPv4;
    final target = await RawDatagramSocket.bind(local, 0);
    addTearDown(target.close);
    var deliveries = 0;
    target.listen((event) {
      if (event != RawSocketEvent.read) return;
      final packet = target.receive();
      if (packet != null) {
        deliveries++;
        target.send(packet.data, packet.address, packet.port);
      }
    });
    final reserved = await RawDatagramSocket.bind(local, 0);
    final port = reserved.port;
    reserved.close();
    final config = compileXrayConfig(
      RoutingPolicy(
        defaultExit: ExitKind.block,
        paths: [
          createPath(
            name: 'Allow the UDP sender',
            conditions: [
              const Condition(ConditionKind.process, 'powershell.exe'),
            ],
            exit: ExitKind.direct,
            priority: 0,
          ),
        ],
      ),
      [],
    );
    config['inbounds'] = [
      {
        'listen': local.address,
        'port': port,
        'protocol': 'dokodemo-door',
        'settings': {
          'address': local.address,
          'port': target.port,
          'network': 'udp',
        },
      },
    ];
    final root = await Directory.systemTemp.createTemp('uni-vpn-udp-process-');
    addTearDown(() => root.delete(recursive: true));
    final file = File.fromUri(root.uri.resolve('config.json'));
    await file.writeAsString(jsonEncode(config));
    final core = await Process.start(executable.path, [
      'run',
      '-c',
      file.path,
    ], environment: environment);
    addTearDown(() async {
      core.kill();
      await core.exitCode.timeout(const Duration(seconds: 3));
    });
    core.stderr.drain<void>();
    final stdout = core.stdout.transform(utf8.decoder);
    final started = Completer<void>();
    final output = stdout.transform(const LineSplitter()).listen((line) {
      if (line.contains(' started') && !started.isCompleted) {
        started.complete();
      }
    });
    addTearDown(output.cancel);
    await started.future.timeout(const Duration(seconds: 5));

    final allowed = await Process.run(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-Command', _udpProcessProbe],
      environment: {'UNI_VPN_TEST_UDP_PORT': '$port'},
    );
    expect(allowed.exitCode, 0, reason: allowed.stderr.toString());
    expect(allowed.stdout.toString().trim(), '86,80,78');

    final control = await RawDatagramSocket.bind(local, 0);
    addTearDown(control.close);
    final controlReply = control
        .where((event) => event == RawSocketEvent.read)
        .map((_) => control.receive()?.data)
        .first
        .timeout(const Duration(milliseconds: 500));
    expect(control.send([86, 80, 78], local, port), 3);
    await expectLater(controlReply, throwsA(isA<TimeoutException>()));
    expect(
      deliveries,
      1,
      reason: 'Only the matching process may reach the target.',
    );
  }, skip: skip);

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
      final process = await Process.start(executable.path, [
        'run',
        '-c',
        file.path,
      ], environment: environment);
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
    skip: skip,
  );
}

const _udpProcessProbe = r'''
$ErrorActionPreference = 'Stop'
$local = [Net.IPAddress]::Loopback
$socket = New-Object Net.Sockets.UdpClient ([Net.IPEndPoint]::new($local, 0))
try {
    $socket.Client.ReceiveTimeout = 2000
    $socket.Connect($local, [int]$env:UNI_VPN_TEST_UDP_PORT)
    $payload = [byte[]](86, 80, 78)
    [void]$socket.Send($payload, $payload.Length)
    $endpoint = [Net.IPEndPoint]::new([Net.IPAddress]::Any, 0)
    $socket.Receive([ref]$endpoint) -join ','
} finally {
    $socket.Dispose()
}
''';
