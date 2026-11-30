import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/backend_io.dart';
import 'package:uni_vpn_client/application/process_shutdown_io.dart';
import 'package:uni_vpn_client/application/tun_readiness_io.dart';
import 'package:uni_vpn_client/application/xray_installer.dart';
import 'package:uni_vpn_client/domain/health_probe.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/profile.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

String _readySnapshot(String name) => jsonEncode({
  'up': true,
  'hasDefaultRoute': true,
  'bestRouteInterface': name,
  'secondaryDnsRouteInterface': name,
  'hasIPv6DefaultRoute': true,
  'bestIPv6RouteInterface': name,
  'dnsServers': ['1.1.1.1', '8.8.8.8'],
});

void main() {
  final executable = File('runtime/xray/v26.10.31/xray.exe');
  for (final allowsUdp443 in [false, true]) {
    test(
      allowsUdp443
          ? 'Vision with UDP/443 enabled still dials the proxy'
          : 'Plain Vision rejects UDP/443 before dialing the proxy',
      () async {
        final root = await Directory.systemTemp.createTemp('uni-vpn-quic-');
        addTearDown(() => root.delete(recursive: true));
        final loopback = InternetAddress.loopbackIPv4;
        final server = await ServerSocket.bind(loopback, 0);
        addTearDown(server.close);
        final outcome = Completer<String>();
        void report(String value) {
          if (!outcome.isCompleted) outcome.complete(value);
        }

        final connections = server.listen((socket) {
          socket.destroy();
          report('proxy dialed');
        });
        addTearDown(connections.cancel);
        final reserved = await RawDatagramSocket.bind(loopback, 0);
        final port = reserved.port;
        reserved.close();
        final profile = parseVlessUri(
          'vless://123e4567-e89b-12d3-a456-426614174000@127.0.0.1:${server.port}'
          '?security=reality&sni=front.example.com&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
          '&flow=xtls-rprx-vision${allowsUdp443 ? '-udp443' : ''}#Test',
        );
        final config = compileXrayConfig(
          const RoutingPolicy().withDefaultExit(ExitKind.vless, profileId: profile.id),
          [profile],
        );
        config['inbounds'] = [
          {
            'listen': '127.0.0.1',
            'port': port,
            'protocol': 'dokodemo-door',
            'settings': {'address': '127.0.0.1', 'port': 443, 'network': 'udp'},
          },
        ];
        final file = await File('${root.path}/config.json').writeAsString(jsonEncode(config));
        final core = await Process.start(executable.absolute.path, ['run', '-c', file.path]);
        addTearDown(() => stopOwnedProcess(core, 'Xray test core'));
        core.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
          if (line.contains('XUDP rejected UDP/443 traffic')) report('rejected locally');
        });
        unawaited(core.stderr.drain<void>());
        unawaited(core.exitCode.then((code) => report('Xray exited ($code)')));
        final client = await RawDatagramSocket.bind(loopback, 0);
        addTearDown(client.close);
        final packets = Timer.periodic(const Duration(milliseconds: 100), (_) {
          client.send([1, 2, 3], loopback, port);
        });
        addTearDown(packets.cancel);
        expect(
          await outcome.future.timeout(const Duration(seconds: 5)),
          allowsUdp443 ? 'proxy dialed' : 'rejected locally',
        );
      },
      skip: !Platform.isWindows || !executable.existsSync(),
    );
  }
  final skipInstalledBackend =
      !Platform.isWindows ||
      !executable.existsSync() ||
      Platform.environment.containsKey('UNI_VPN_XRAY_PATH');

  Future<Directory> installTestCore() async {
    final support = await Directory.systemTemp.createTemp('uni-vpn-xray-core-');
    addTearDown(() => support.delete(recursive: true));
    final source = executable.parent;
    final installed = await Directory('${support.path}/xray/$xrayVersion')
        .create(recursive: true);
    for (final name in [
      '.verified-release',
      'xray.exe',
      'wintun.dll',
      'geosite.dat',
      'geoip.dat',
    ]) {
      await File('${source.path}/$name').copy('${installed.path}/$name');
    }
    return support;
  }

  test(
    'Windows backend removes the temporary config while Xray is still running',
    () async {
      final support = await installTestCore();
      final file = File('${support.path}/private/active-config.json');
      late Process runningCore;
      late int healthPort;
      final backend = WindowsXrayBackend(
        supportDirectory: () async => support,
        tunReadiness: WindowsTunReadiness(
          readSnapshot: (name) async {
            expect(await file.exists(), isTrue);
            return _readySnapshot(name);
          },
        ),
        startProcess: (executable, arguments) async {
          final startsTraffic = !arguments.contains('-test');
          if (startsTraffic) {
            final config = jsonDecode(await file.readAsString());
            healthPort = config['inbounds'].single['port'] as int;
          }
          final process = await Process.start(
            executable.path,
            arguments,
            workingDirectory: executable.parent.path,
          );
          if (startsTraffic) runningCore = process;
          return process;
        },
      );
      addTearDown(backend.coreDiagnostics.dispose);
      final configuration = compileXrayConfig(const RoutingPolicy(), []);
      configuration['inbounds'] = <Map<String, Object?>>[];
      try {
        await backend.connect(configuration);
        expect(await file.exists(), isFalse);
        final socket = await Socket.connect(
          InternetAddress.loopbackIPv4,
          healthPort,
          timeout: const Duration(seconds: 2),
        );
        socket.destroy();
      } finally {
        await backend.disconnect();
      }
      await runningCore.exitCode.timeout(const Duration(seconds: 2));
    },
    skip: skipInstalledBackend,
  );

  test(
    'Disconnect stops a running health route query before returning',
    () async {
      final support = await installTestCore();
      final ticks = StreamController<void>.broadcast();
      final queryStarted = Completer<void>();
      Process? healthQuery;
      var startupQuery = true;
      var queryExited = false;
      final backend = WindowsXrayBackend(
        supportDirectory: () async => support,
        healthTicks: ticks.stream,
        tunReadiness: WindowsTunReadiness(
          startProcess: (_) async {
            final isStartup = startupQuery;
            startupQuery = false;
            final child = await Process.start(
              'powershell.exe',
              [
                '-NoProfile',
                '-NonInteractive',
                '-Command',
                isStartup
                    ? r'[Console]::WriteLine($env:UNI_VPN_TEST_ROUTE_SNAPSHOT)'
                    : 'Start-Sleep -Seconds 30',
              ],
              environment: {
                'UNI_VPN_TEST_ROUTE_SNAPSHOT': _readySnapshot('uni-vpn'),
              },
            );
            if (!isStartup) {
              healthQuery = child;
              unawaited(child.exitCode.then((_) => queryExited = true));
              queryStarted.complete();
            }
            return child;
          },
        ),
      );
      addTearDown(backend.coreDiagnostics.dispose);
      final config = compileXrayConfig(const RoutingPolicy(), []);
      config['inbounds'] = <Map<String, Object?>>[];
      try {
        await backend.connect(config);
        ticks.add(null);
        await queryStarted.future.timeout(const Duration(seconds: 5));
        await backend.disconnect().timeout(const Duration(seconds: 5));
        expect(queryExited, isTrue);
      } finally {
        await backend.disconnect();
        await ticks.close();
        if (healthQuery case final child?) {
          await stopOwnedProcess(child, 'Test health query');
        }
      }
    },
    skip: skipInstalledBackend,
  );

  test(
    'Windows backend rejects invalid configuration before networking',
    () async {
      final support = await installTestCore();
      final backend = WindowsXrayBackend(supportDirectory: () async => support);
      final invalid = RoutingPolicy(
        paths: [
          createPath(
            name: 'Missing category',
            conditions: const [
              Condition(ConditionKind.geosite, 'uni-vpn-nonexistent-category'),
            ],
            exit: ExitKind.block,
            priority: 0,
          ),
        ],
      );
      final stoppedBeforeNetwork = StateError('Do not start TUN in this test.');
      var calls = 0;
      Future<void> beforeNetworking() async {
        calls++;
        throw stoppedBeforeNetwork;
      }

      await expectLater(
        backend.connect(
          compileXrayConfig(invalid, []),
          beforeNetworking: beforeNetworking,
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'Xray rejected the generated configuration.',
          ),
        ),
      );
      expect(calls, 0);
      await expectLater(
        backend.connect(
          compileXrayConfig(const RoutingPolicy(), []),
          beforeNetworking: beforeNetworking,
        ),
        throwsA(same(stoppedBeforeNetwork)),
      );
      expect(calls, 1);
      expect(
        await File('${support.path}/private/active-config.json').exists(),
        isFalse,
      );
    },
    skip: skipInstalledBackend,
  );

  for (final cancel in [true, false]) {
    test(
      'Windows backend stops a stalled validator on ${cancel ? 'cancellation' : 'deadline'}',
      () async {
        final support = await installTestCore();
        final config = File('${support.path}/private/active-config.json');
        final started = Completer<Process>();
        final beforeNetworking = StateError('Stop before starting TUN.');
        var networkAttempts = 0;
        var validationAttempts = 0;
        final backend = WindowsXrayBackend(
          supportDirectory: () async => support,
          validationTimeout: cancel
              ? const Duration(seconds: 2)
              : const Duration(milliseconds: 300),
          startProcess: (file, arguments) async {
            expect(arguments, contains('-test'));
            expect(await config.exists(), isTrue);
            if (validationAttempts++ > 0) {
              return Process.start(
                file.path,
                arguments,
                workingDirectory: file.parent.path,
              );
            }
            final child = await Process.start('powershell.exe', [
              '-NoProfile',
              '-NonInteractive',
              '-WindowStyle',
              'Hidden',
              '-Command',
              'Start-Sleep -Seconds 25',
            ]);
            started.complete(child);
            return child;
          },
        );
        addTearDown(backend.coreDiagnostics.dispose);
        final configuration = compileXrayConfig(const RoutingPolicy(), []);
        Future<void> tryConnect() => backend.connect(
          configuration,
          beforeNetworking: () async {
            networkAttempts++;
            throw beforeNetworking;
          },
        );
        final pending = tryConnect();
        final expectation = expectLater(
          pending.timeout(const Duration(seconds: 5)),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              cancel
                  ? 'Xray startup cancelled.'
                  : 'Xray configuration validation timed out. Retry Connect.',
            ),
          ),
        );
        try {
          final child = await started.future.timeout(
            const Duration(seconds: 4),
          );
          if (cancel) backend.cancelStartup();
          await expectation;
          await child.exitCode.timeout(const Duration(seconds: 1));
          expect(networkAttempts, 0);
          expect(await config.exists(), isFalse);
          if (cancel) {
            await expectLater(tryConnect(), throwsA(same(beforeNetworking)));
            expect(networkAttempts, 1);
            expect(await config.exists(), isFalse);
          }
        } finally {
          backend.cancelStartup();
          try {
            await pending;
          } catch (_) {
            // The test already checks the startup error.
          }
        }
      },
      skip: skipInstalledBackend,
    );
  }

  test(
    'Windows backend retries deleting a locked temporary configuration',
    () async {
      final support = await installTestCore();
      final backend = WindowsXrayBackend(supportDirectory: () async => support);
      final config = File('${support.path}/private/active-config.json');
      const startupFailure = 'Stop the test before starting TUN.';
      const cleanupFailure = 'Could not remove the temporary Xray configuration.';
      final deletionFailed = throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'Could not remove the temporary Xray configuration. Close any program using it and retry cleanup.',
        ),
      );
      Process? lockHolder;
      try {
        await expectLater(
          backend.connect(
            compileXrayConfig(const RoutingPolicy(), []),
            beforeNetworking: () async {
              final holder = await Process.start(
                'powershell.exe',
                [
                  '-NoProfile',
                  '-NonInteractive',
                  '-Command',
                  r'''
$ErrorActionPreference = 'Stop'
$handle = [IO.File]::Open($env:UNI_VPN_TEST_CONFIG, 'Open', 'Read', 'Read')
try {
    [Console]::WriteLine('locked')
    Start-Sleep -Seconds 60
} finally { $handle.Dispose() }
''',
                ],
                environment: {'UNI_VPN_TEST_CONFIG': config.path},
              );
              lockHolder = holder;
              holder.stderr.drain<void>();
              expect(
                await holder.stdout
                    .transform(utf8.decoder)
                    .transform(const LineSplitter())
                    .first
                    .timeout(const Duration(seconds: 10)),
                'locked',
              );
              throw StateError(startupFailure);
            },
          ),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              allOf(contains(startupFailure), contains(cleanupFailure)),
            ),
          ),
        );
        expect(await config.exists(), isTrue);
        await expectLater(backend.disconnect(), deletionFailed);
        expect(await config.exists(), isTrue);

        await stopOwnedProcess(lockHolder!, 'Test file lock');
        lockHolder = null;
        await backend.disconnect();
        expect(await config.exists(), isFalse);
      } finally {
        final holder = lockHolder;
        if (holder != null) {
          holder.kill();
          await holder.exitCode.timeout(const Duration(seconds: 10));
        }
      }
    },
    skip: skipInstalledBackend,
  );

  test(
    'pinned Xray accepts generated VLESS, TUN, and geodata configuration',
    () async {
      final profile = VlessProfile(
        id: 'test-profile',
        name: 'Example',
        address: 'vpn.example.com',
        port: 443,
        userId: '123e4567-e89b-12d3-a456-426614174000',
        serverName: 'www.example.com',
        publicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        shortId: 'abcd',
        fingerprint: 'chrome',
        flow: 'xtls-rprx-vision',
        spiderX: '/',
      );
      final policy = RoutingPolicy(
        paths: [
          createPath(
            name: 'Ads',
            conditions: [
              const Condition(ConditionKind.geosite, 'category-ads-all'),
            ],
            exit: ExitKind.block,
            priority: 10,
          ),
          createPath(
            name: 'RU',
            conditions: [
              const Condition(ConditionKind.geosite, 'category-ru'),
              const Condition(ConditionKind.geoip, 'ru'),
            ],
            exit: ExitKind.direct,
            priority: 20,
          ),
          createPath(
            name: 'Proxy',
            conditions: [const Condition(ConditionKind.domain, 'chatgpt.com')],
            exit: ExitKind.vless,
            profileId: profile.id,
            priority: 30,
          ),
        ],
      );
      final directory = await Directory.systemTemp.createTemp(
        'uni-vpn-xray-test-',
      );
      final configFile = File(
        '${directory.path}${Platform.pathSeparator}config.json',
      );
      try {
        await configFile.writeAsString(
          jsonEncode(
            addHealthProbe(compileXrayConfig(policy, [profile]), port: 18765),
          ),
        );
        final result = await Process.run(
          executable.absolute.path,
          ['run', '-test', '-c', configFile.path],
          environment: {'XRAY_LOCATION_ASSET': executable.absolute.parent.path},
        );
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
      } finally {
        if (await configFile.exists()) await configFile.delete();
        await directory.delete();
      }
    },
    skip: !executable.existsSync(),
  );
}
