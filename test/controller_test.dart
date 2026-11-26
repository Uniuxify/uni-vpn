import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/app_controller.dart';
import 'package:uni_vpn_client/application/backend.dart';
import 'package:uni_vpn_client/application/repository.dart';
import 'package:uni_vpn_client/application/rule_data_validator.dart';
import 'package:uni_vpn_client/application/zapret_manager.dart';
import 'package:uni_vpn_client/application/zapret_strategy_test.dart';
import 'package:uni_vpn_client/application/xray_installer.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/profile.dart';
import 'package:uni_vpn_client/domain/routing_profiles.dart';
import 'package:uni_vpn_client/domain/zapret_plan.dart';
import 'package:uni_vpn_client/domain/zapret_release.dart';

class _Backend implements VpnBackend {
  _Backend({this.fail = false, this.connectGate, this.validationGate});
  final bool fail;
  final Completer<void>? connectGate;
  final Completer<void>? validationGate;
  int disconnectCount = 0;
  int prepareCount = 0;
  int connectCount = 0;
  bool failDisconnect = false;
  final exitEvents = StreamController<String>.broadcast();
  @override
  Stream<String> get unexpectedExits => exitEvents.stream;
  @override
  Future<void> prepare() async {
    prepareCount++;
  }

  @override
  Future<void> connect(
    Map<String, Object?> configuration, {
    Future<void> Function()? beforeNetworking,
  }) async {
    if (validationGate != null) await validationGate!.future;
    if (beforeNetworking != null) await beforeNetworking();
    connectCount++;
    if (connectGate != null) await connectGate!.future;
    if (fail) throw StateError('Xray failed');
  }

  @override
  Future<void> disconnect() async {
    disconnectCount++;
    if (failDisconnect) {
      throw StateError('Cleanup is incomplete. Retry Disconnect.');
    }
  }
}

class _RejectingRuleDataValidator implements RuleDataValidator {
  int calls = 0;

  @override
  Future<void> validate(RoutingPolicy policy) async {
    calls++;
    throw const FormatException('Unknown geosite category.');
  }
}

class _PendingRuleDataValidator implements RuleDataValidator {
  final gate = Completer<void>();
  @override
  Future<void> validate(RoutingPolicy policy) => gate.future;
}

class _CorruptRoutingRepository extends MemoryRepository {
  @override
  Future<RoutingProfiles?> loadRoutingProfiles() async {
    throw const FormatException('Invalid routing catalog.');
  }
}

class _ZapretWithoutPhysicalRoute extends MemoryZapretManager {
  @override
  Future<void> start(
    ZapretPlan plan, {
    required String version,
    required String strategy,
    bool bindToPhysicalInterface = false,
  }) async {
    if (bindToPhysicalInterface) throw StateError('No physical IPv4 route.');
    await super.start(plan, version: version, strategy: strategy);
  }
}

class _PendingZapretUpdate extends MemoryZapretManager {
  final started = Completer<void>();
  final finish = Completer<void>();

  @override
  Future<List<String>> strategies(String version) async =>
      version == '1.10.4' ? ['general.bat'] : super.strategies(version);

  @override
  Future<void> install(ZapretRelease release) async {
    started.complete();
    await finish.future;
    await super.install(release);
    availableStrategies = ['general (New).bat'];
  }
}

class _ExitingZapret extends MemoryZapretManager {
  @override
  Future<void> start(
    ZapretPlan plan, {
    required String version,
    required String strategy,
    bool bindToPhysicalInterface = false,
  }) async {
    await super.start(
      plan,
      version: version,
      strategy: strategy,
      bindToPhysicalInterface: bindToPhysicalInterface,
    );
    exitEvents.add('Zapret stopped just after readiness.');
    await Future<void>.delayed(Duration.zero);
  }
}

class _FailingZapretCleanup extends MemoryZapretManager {
  bool failStop = true;

  @override
  Future<void> stop() async {
    if (failStop) throw StateError('Zapret is still running.');
    await super.stop();
  }
}

class _StrategyProbe implements ZapretProbe {
  _StrategyProbe(this.manager);
  final MemoryZapretManager manager;

  @override
  Future<Duration?> check(ZapretTarget target) async {
    if (manager.activeStrategy == 'general (B).bat') {
      return const Duration(milliseconds: 20);
    }
    return target == ZapretTarget.youtube
        ? const Duration(milliseconds: 40)
        : null;
  }
}

class _CancelOnFirstProbe implements ZapretProbe {
  _CancelOnFirstProbe(this.manager);
  final MemoryZapretManager manager;
  late void Function() cancel;

  @override
  Future<Duration?> check(ZapretTarget target) async {
    if (manager.activeStrategy != null && target == ZapretTarget.youtube) {
      cancel();
    }
    return manager.activeStrategy == null
        ? null
        : const Duration(milliseconds: 10);
  }
}

Future<(AppController, MemoryZapretManager)> _setup(
  _Backend backend, {
  bool withStrategyTester = false,
  MemoryZapretManager? zapretManager,
}) async {
  final profile = parseVlessUri(
    'vless://123e4567-e89b-12d3-a456-426614174000@vpn.example.com:443?security=reality&sni=www.example.com&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=abcd&fp=chrome&type=tcp#Home',
  );
  final proxy = createPath(
    name: 'Proxy',
    conditions: [const Condition(ConditionKind.domain, 'example.com')],
    exit: ExitKind.vless,
    profileId: profile.id,
    priority: 10,
  );
  final discord = createPath(
    name: 'Discord',
    conditions: [const Condition(ConditionKind.domainSuffix, 'discord.com')],
    exit: ExitKind.direct,
    priority: 20,
    zapret: true,
  );
  final repository = MemoryRepository()
    ..policy = RoutingPolicy(paths: [proxy, discord])
    ..profiles = [profile];
  final zapret = (zapretManager ?? MemoryZapretManager())
    ..installed = '1.10.4'
    ..availableStrategies = ['general.bat'];
  final controller = AppController(
    repository: repository,
    backend: backend,
    zapretManager: zapret,
    zapretStrategyTester: withStrategyTester
        ? ZapretStrategyTester(manager: zapret, probe: _StrategyProbe(zapret))
        : null,
    xrayInstaller: MemoryXrayInstaller(),
  );
  await controller.initialize();
  return (controller, zapret);
}

void main() {
  test(
    'An unreadable routing catalog blocks Connect and policy writes',
    () async {
      final repository = _CorruptRoutingRepository();
      final backend = _Backend();
      final controller = AppController(
        repository: repository,
        backend: backend,
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
      addTearDown(controller.dispose);
      await expectLater(controller.initialize(), throwsFormatException);
      await controller.connect();
      expect(controller.status, ConnectionStatus.error);
      expect(backend.connectCount, 0);
      await expectLater(
        controller.createRoutingProfile('Replacement'),
        throwsStateError,
      );
      expect(repository.routingProfiles, isNull);
    },
  );
  test('Inactive routing profiles protect proxy references and cannot replace a live policy', () async {
    final proxy = parseVlessUri(
      'vless://123e4567-e89b-12d3-a456-426614174000@vpn.example.com:443?security=reality&sni=www.example.com&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA#Home',
    );
    final repository = MemoryRepository()
      ..profiles = [proxy]
      ..policy = const RoutingPolicy().withDefaultExit(
        ExitKind.vless,
        profileId: proxy.id,
      );
    final controller = AppController(
      repository: repository,
      backend: _Backend(),
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    final original = controller.activeRoutingProfileId;
    await controller.createRoutingProfile('Secondary');
    final secondary = controller.activeRoutingProfileId;
    await expectLater(controller.deleteProfile(proxy.id), throwsStateError);
    expect(await repository.loadProfiles(), [proxy]);

    await controller.connect();
    expect(controller.status, ConnectionStatus.connected);
    await expectLater(
      controller.selectRoutingProfile(original),
      throwsStateError,
    );
    expect(controller.activeRoutingProfileId, secondary);
    expect(controller.policy.defaultExit, ExitKind.direct);
    await controller.disconnect();
    await controller.selectRoutingProfile(original);
    expect(controller.policy.defaultProfileId, proxy.id);
  });

  test(
    'Cancelling during preparation prevents the network from starting',
    () async {
      final permission = Completer<void>();
      final backend = _Backend();
      final zapret = MemoryZapretManager();
      final controller = AppController(
        repository: MemoryRepository(),
        backend: backend,
        zapretManager: zapret,
        verifyNetworkPrivileges: () => permission.future,
      );
      addTearDown(controller.dispose);
      final states = <ConnectionStatus>[];
      controller.addListener(() => states.add(controller.status));
      final activation = controller.connect();
      expect(controller.status, ConnectionStatus.preparing);
      controller.cancelConnect();
      expect(controller.status, ConnectionStatus.disconnecting);
      permission.complete();
      await activation;
      expect(backend.connectCount, 0);
      expect(zapret.startCount, 0);
      expect(states, isNot(contains(ConnectionStatus.connecting)));
      expect(controller.status, ConnectionStatus.disconnected);
    },
  );

  test('Cancellation reports cleanup failure and supports retry', () async {
    final startup = Completer<void>();
    final backend = _Backend(connectGate: startup)..failDisconnect = true;
    final controller = AppController(
      repository: MemoryRepository(),
      backend: backend,
      zapretManager: MemoryZapretManager(),
    );
    addTearDown(controller.dispose);
    final activation = controller.connect();
    await Future<void>.delayed(Duration.zero);
    expect(controller.status, ConnectionStatus.connecting);
    controller.cancelConnect();
    startup.complete();
    await activation;
    expect(controller.status, ConnectionStatus.error);
    expect(
      controller.error,
      contains('Connection cancellation cleanup failed'),
    );
    backend.failDisconnect = false;
    await controller.disconnect();
    expect(controller.status, ConnectionStatus.disconnected);
    expect(backend.disconnectCount, 2);
  });
  test(
    'Missing Windows privileges prevents starting either network component',
    () async {
      final backend = _Backend();
      final zapret = MemoryZapretManager()
        ..installed = '1.10.4'
        ..availableStrategies = ['general.bat'];
      final repository = MemoryRepository()
        ..policy = RoutingPolicy(
          paths: [
            createPath(
              name: 'Site',
              conditions: const [
                Condition(ConditionKind.domainSuffix, 'example.com'),
              ],
              exit: ExitKind.direct,
              priority: 10,
              zapret: true,
            ),
          ],
        );
      final controller = AppController(
        repository: repository,
        backend: backend,
        zapretManager: zapret,
        xrayInstaller: MemoryXrayInstaller(),
        zapretStrategyTester: ZapretStrategyTester(
          manager: zapret,
          probe: _StrategyProbe(zapret),
        ),
        verifyNetworkPrivileges: () async =>
            throw StateError('Run as administrator.'),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await expectLater(controller.testZapretStrategies(), throwsStateError);
      expect(zapret.startCount, 0);
      expect(controller.busy, isFalse);
      expect(controller.zapretBusy, isFalse);
      await controller.connect();
      expect(controller.status, ConnectionStatus.error);
      expect(controller.error, 'Run as administrator.');
      expect(zapret.startCount, 0);
      expect(backend.connectCount, 0);
      expect(await repository.loadPolicy(), same(repository.policy));
    },
  );

  test('URI imports keep different ports separate and preserve routed profile identity', () async {
    final repository = MemoryRepository();
    final controller = AppController(
      repository: repository,
      backend: _Backend(),
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    addTearDown(controller.dispose);
    String link(int port, String name) =>
        'vless://123e4567-e89b-12d3-a456-426614174000@vpn.example.com:$port?security=reality&sni=front.example.com&pbk=public-key&sid=abcd&type=tcp#$name';
    await controller.importProfile(link(443, 'First'));
    final originalId = controller.profiles.single.id;
    await controller.savePolicy(
      const RoutingPolicy().withDefaultExit(
        ExitKind.vless,
        profileId: originalId,
      ),
    );
    await controller.importProfile(link(8443, 'Second'));
    expect(controller.profiles.length, 2);
    expect(controller.profiles.first.id, originalId);
    expect(controller.profiles.first.port, 443);
    expect(controller.policy.defaultProfileId, originalId);
    final secondId = controller.profiles.last.id;
    await controller.importProfile(link(8443, 'Updated'));
    expect(controller.profiles.length, 2);
    expect(controller.profiles.last.id, secondId);
    expect(controller.profiles.last.name, 'Updated');
    expect(repository.profiles.first.name, 'First');
  });
  test(
    'Pending policy validation blocks overlapping edits and connection startup',
    () async {
      final validator = _PendingRuleDataValidator();
      final repository = MemoryRepository();
      final controller = AppController(
        repository: repository,
        backend: _Backend(),
        ruleDataValidator: validator,
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
      final pending = controller.savePolicy(
        const RoutingPolicy(defaultExit: ExitKind.block),
      );
      addTearDown(() async {
        if (!validator.gate.isCompleted) validator.gate.complete();
        await pending;
        controller.dispose();
      });
      expect(controller.busy, isTrue);
      await expectLater(
        controller.savePolicy(const RoutingPolicy()),
        throwsStateError,
      );
      await expectLater(
        controller.moveCanvasNode('pc', const NodePosition(1, 2)),
        throwsStateError,
      );
      await controller.connect();
      expect(controller.status, ConnectionStatus.disconnected);
      expect(repository.policy.defaultExit, ExitKind.direct);
      validator.gate.complete();
      await pending;
      expect(controller.busy, isFalse);
      expect(repository.policy.defaultExit, ExitKind.block);
    },
  );

  test('Startup blocks policy edits and failed validation releases the policy lock', () async {
    final gate = Completer<void>();
    final controller = AppController(
      repository: MemoryRepository(),
      backend: _Backend(connectGate: gate),
      ruleDataValidator: _RejectingRuleDataValidator(),
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    addTearDown(controller.dispose);
    final connecting = controller.connect();
    await expectLater(
      controller.savePolicy(const RoutingPolicy(defaultExit: ExitKind.block)),
      throwsStateError,
    );
    gate.complete();
    await connecting;
    await controller.disconnect();
    await expectLater(
      controller.savePolicy(const RoutingPolicy(defaultExit: ExitKind.block)),
      throwsFormatException,
    );
    expect(controller.busy, isFalse);
    expect(controller.policy.defaultExit, ExitKind.direct);
  });
  test(
    'Restore validates dependencies and refuses active or missing history',
    () async {
      final repository = MemoryRepository();
      final controller = AppController(
        repository: repository,
        backend: _Backend(),
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
      addTearDown(controller.dispose);
      await expectLater(controller.restorePreviousPolicy(), throwsStateError);
      repository.previousPolicy = const RoutingPolicy(
        defaultExit: ExitKind.vless,
        defaultProfileId: 'missing',
      );
      await expectLater(
        controller.restorePreviousPolicy(),
        throwsFormatException,
      );
      expect(repository.policy.defaultExit, ExitKind.direct);
      repository.previousPolicy = const RoutingPolicy(
        defaultExit: ExitKind.block,
      );
      controller.status = ConnectionStatus.connected;
      await expectLater(controller.restorePreviousPolicy(), throwsStateError);
      expect(repository.policy.defaultExit, ExitKind.direct);
    },
  );
  test('Failed cleanup is visible and Disconnect can be retried', () async {
    final backend = _Backend()..failDisconnect = true;
    final controller = AppController(
      repository: MemoryRepository(),
      backend: backend,
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    addTearDown(controller.dispose);
    controller.status = ConnectionStatus.connected;
    await controller.disconnect();
    expect(controller.status, ConnectionStatus.error);
    expect(controller.error, contains('Cleanup is incomplete'));
    expect(controller.busy, isFalse);
    backend.failDisconnect = false;
    await controller.disconnect();
    expect(controller.status, ConnectionStatus.disconnected);
    expect(controller.error, isEmpty);
    expect(backend.disconnectCount, 2);
  });
  test('Layout changes while connected preserve traffic and reconnection is rejected', () async {
    final repository = MemoryRepository();
    final backend = _Backend();
    final controller = AppController(
      repository: repository,
      backend: backend,
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    final path = createPath(
      name: 'Example',
      conditions: [const Condition(ConditionKind.domain, 'example.com')],
      exit: ExitKind.block,
      priority: 0,
    );
    await controller.savePolicy(RoutingPolicy(paths: [path]));
    controller.status = ConnectionStatus.connected;
    await controller.moveCanvasNode('pc', const NodePosition(100, 200));
    expect(repository.policy.nodePositions['pc']!.y, 200);
    expect(repository.policy.paths.single.toJson(), path.toJson());
    expect(controller.status, ConnectionStatus.connected);
    expect(backend.disconnectCount, 0);
    await expectLater(
      controller.reconnectCanvasPath(path.id, ExitKind.direct, null),
      throwsStateError,
    );
    expect(
      analyzePath(repository.policy.paths.single).exit.exit,
      ExitKind.block,
    );
  });
  test(
    'manual profile edit preserves its ID and delete protects routes',
    () async {
      final repository = MemoryRepository();
      final controller = AppController(
        repository: repository,
        backend: _Backend(),
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
      await controller.initialize();
      Future<void> save({String? id, String name = 'Home'}) =>
          controller.saveManualProfile(
            id: id,
            name: name,
            address: 'vpn.example.com',
            port: 443,
            userId: '123e4567-e89b-12d3-a456-426614174000',
            serverName: 'front.example.com',
            publicKey: 'public-key',
            shortId: 'abcd',
            fingerprint: 'chrome',
            flow: 'xtls-rprx-vision',
            spiderX: '/',
          );
      await save();
      final id = repository.profiles.single.id;
      await save(id: id, name: 'Edited');
      expect(repository.profiles.single.id, id);
      expect(repository.profiles.single.name, 'Edited');
      final used = controller.policy.withDefaultExit(
        ExitKind.vless,
        profileId: id,
      );
      await controller.savePolicy(used);
      await expectLater(controller.deleteProfile(id), throwsStateError);
      expect(repository.profiles.single.id, id);
      await controller.savePolicy(used.withDefaultExit(ExitKind.direct));
      final path = createPath(
        name: 'Proxy path',
        conditions: const [Condition(ConditionKind.domain, 'example.com')],
        exit: ExitKind.vless,
        profileId: id,
        priority: 10,
      );
      await controller.savePolicy(RoutingPolicy(paths: [path]));
      await expectLater(controller.deleteProfile(id), throwsStateError);
      expect(repository.profiles.single.id, id);
      await controller.savePolicy(const RoutingPolicy());
      await controller.deleteProfile(id);
      expect(repository.profiles, isEmpty);
      controller.dispose();
    },
  );

  test('invalid geodata cannot replace a saved policy', () async {
    final repository = MemoryRepository();
    final validator = _RejectingRuleDataValidator();
    final controller = AppController(
      repository: repository,
      backend: _Backend(),
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
      ruleDataValidator: validator,
    );
    await controller.initialize();
    final prior = controller.policy;
    final invalid = prior.copyWith(
      paths: [
        createPath(
          name: 'Bad category',
          conditions: const [Condition(ConditionKind.geosite, 'missing')],
          exit: ExitKind.block,
          priority: 10,
        ),
      ],
    );
    await expectLater(controller.savePolicy(invalid), throwsFormatException);
    expect(validator.calls, 1);
    expect(identical(controller.policy, prior), isTrue);
    expect(identical(repository.policy, prior), isTrue);
    controller.dispose();
  });

  test('application initialization prepares backend cleanup', () async {
    final backend = _Backend();
    final (controller, _) = await _setup(backend);
    expect(backend.prepareCount, 1);
    controller.dispose();
  });

  test(
    'cancelled strategy run never applies a partial recommendation',
    () async {
      final manager = MemoryZapretManager()
        ..installed = '1.10.4'
        ..availableStrategies = ['general (A).bat', 'general (B).bat'];
      final repository = MemoryRepository();
      final probe = _CancelOnFirstProbe(manager);
      final controller = AppController(
        repository: repository,
        backend: _Backend(),
        zapretManager: manager,
        zapretStrategyTester: ZapretStrategyTester(
          manager: manager,
          probe: probe,
        ),
        xrayInstaller: MemoryXrayInstaller(),
      );
      probe.cancel = controller.stopZapretTests;
      await controller.initialize();
      await controller.testZapretStrategies();
      expect(controller.zapretTestReport!.results.length, 1);
      expect(
        controller.zapretTestReport!.recommendedStrategy,
        'general (A).bat',
      );
      expect(controller.zapretTestApplied, isFalse);
      expect(repository.zapretStrategy, isNull);
    },
  );

  test('strategy test selects an observed improvement and saves it', () async {
    final (controller, zapret) = await _setup(
      _Backend(),
      withStrategyTester: true,
    );
    controller.zapretStrategies = ['general (A).bat', 'general (B).bat'];
    await controller.testZapretStrategies();
    expect(controller.zapretTestReport!.recommendedStrategy, 'general (B).bat');
    expect(controller.selectedZapretStrategy, 'general (B).bat');
    expect(await controller.repository.loadZapretStrategy(), 'general (B).bat');
    expect(controller.zapretTestApplied, isTrue);
    expect(zapret.startCount, 2);
    expect(zapret.stopCount, 2);
    expect(controller.zapretBusy, isFalse);
  });

  test(
    'Installing or switching Zapret clears the previous measurements',
    () async {
      final (controller, zapret) = await _setup(
        _Backend(),
        withStrategyTester: true,
      );
      addTearDown(controller.dispose);
      zapret.availableStrategies = ['general (A).bat', 'general (B).bat'];
      controller.zapretStrategies = zapret.availableStrategies;
      zapret.latest = const ZapretRelease(
        version: '1.10.5',
        sha256:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      );

      await controller.testZapretStrategies();
      expect(controller.zapretTestReport, isNotNull);
      await controller.installZapret();
      expect(controller.zapretInstalled, '1.10.5');
      expect(controller.zapretTestReport, isNull);
      expect(controller.zapretTestApplied, isFalse);
      expect(controller.selectedZapretStrategy, 'general (B).bat');

      await controller.testZapretStrategies();
      expect(controller.zapretTestReport, isNotNull);
      await controller.selectZapretVersion('1.10.4');
      expect(controller.zapretInstalled, '1.10.4');
      expect(controller.zapretTestReport, isNull);
      expect(controller.zapretTestApplied, isFalse);
      expect(controller.selectedZapretStrategy, 'general (B).bat');
    },
  );

  test('A strategy cleanup failure blocks further tests and Connect', () async {
    final backend = _Backend();
    final zapret = _FailingZapretCleanup();
    final (controller, _) = await _setup(
      backend,
      withStrategyTester: true,
      zapretManager: zapret,
    );
    addTearDown(controller.dispose);
    controller.zapretStrategies = ['general.bat', 'general (B).bat'];

    await expectLater(
      controller.testZapretStrategies(),
      throwsA(isA<ZapretTestCleanupFailure>()),
    );
    expect(controller.status, ConnectionStatus.error);
    expect(controller.error, contains('Retry cleanup'));
    expect(controller.cleanupRequired, isTrue);
    expect(zapret.activeStrategy, 'general.bat');
    await expectLater(controller.testZapretStrategies(), throwsStateError);
    await controller.connect();
    expect(zapret.startCount, 1);
    expect(backend.connectCount, 0);

    zapret.failStop = false;
    await controller.disconnect();
    expect(zapret.activeStrategy, isNull);
    expect(controller.cleanupRequired, isFalse);
    expect(controller.status, ConnectionStatus.disconnected);
    await controller.connect();
    expect(controller.status, ConnectionStatus.connected);
    await controller.disconnect();
  });

  test(
    'unexpected Zapret exit clears connected status and stops Xray',
    () async {
      final backend = _Backend();
      final (controller, zapret) = await _setup(backend);
      await controller.connect();
      final cleaned = Completer<void>();
      controller.addListener(() {
        if (!controller.busy &&
            controller.status == ConnectionStatus.error &&
            !cleaned.isCompleted) {
          cleaned.complete();
        }
      });
      zapret.exitEvents.add('Zapret exited with code 3');
      await cleaned.future.timeout(const Duration(seconds: 2));
      expect(controller.error, contains('code 3'));
      expect(backend.disconnectCount, 1);
      expect(zapret.stopCount, 1);
      controller.dispose();
      await zapret.exitEvents.close();
    },
  );

  test('Zapret exit during Xray startup rolls back both processes', () async {
    final gate = Completer<void>();
    final backend = _Backend(connectGate: gate);
    final (controller, zapret) = await _setup(backend);
    final connecting = controller.connect();
    await Future<void>.delayed(Duration.zero);
    expect(controller.status, ConnectionStatus.connecting);
    zapret.exitEvents.add('Zapret exited during startup');
    await Future<void>.delayed(Duration.zero);
    gate.complete();
    await connecting;
    expect(controller.status, ConnectionStatus.error);
    expect(controller.error, contains('during startup'));
    expect(backend.disconnectCount, 1);
    expect(zapret.stopCount, 1);
    controller.dispose();
    await zapret.exitEvents.close();
  });

  test('An observed Zapret exit prevents Xray startup', () async {
    final backend = _Backend();
    final zapret = _ExitingZapret();
    final (controller, _) = await _setup(backend, zapretManager: zapret);
    addTearDown(zapret.exitEvents.close);
    addTearDown(controller.dispose);
    await controller.connect();
    expect(backend.connectCount, 0);
    expect(controller.status, ConnectionStatus.error);
    expect(controller.error, 'Zapret stopped just after readiness.');
    expect(zapret.stopCount, 1);
  });

  test('An Xray exit just before activation never reports Connected', () async {
    final ready = Completer<void>();
    final backend = _Backend(connectGate: ready);
    final (controller, zapret) = await _setup(backend);
    addTearDown(backend.exitEvents.close);
    addTearDown(controller.dispose);
    final states = <ConnectionStatus>[];
    controller.addListener(() => states.add(controller.status));
    final connecting = controller.connect();
    await Future<void>.delayed(Duration.zero);
    expect(controller.status, ConnectionStatus.connecting);
    expect(backend.connectCount, 1);

    backend.exitEvents.add('Xray stopped just after readiness.');
    await Future<void>.delayed(Duration.zero);
    ready.complete();
    await connecting;
    expect(states, isNot(contains(ConnectionStatus.connected)));
    expect(controller.status, ConnectionStatus.error);
    expect(controller.error, 'Xray stopped just after readiness.');
    expect(backend.disconnectCount, 1);
    expect(zapret.stopCount, 1);

    await controller.connect();
    expect(controller.status, ConnectionStatus.connected);
    await controller.disconnect();
  });

  test(
    'unexpected Xray exit clears connected status and stops Zapret',
    () async {
      final backend = _Backend();
      final (controller, zapret) = await _setup(backend);
      await controller.connect();
      expect(controller.status, ConnectionStatus.connected);
      final cleaned = Completer<void>();
      controller.addListener(() {
        if (!controller.busy &&
            controller.status == ConnectionStatus.error &&
            !cleaned.isCompleted) {
          cleaned.complete();
        }
      });
      backend.exitEvents.add('Xray exited with code 2');
      await cleaned.future.timeout(const Duration(seconds: 2));
      expect(controller.error, contains('code 2'));
      expect(backend.disconnectCount, 1);
      expect(zapret.stopCount, 1);
      controller.dispose();
      await backend.exitEvents.close();
    },
  );

  test('saving a missing default proxy preserves the working policy', () async {
    final (controller, _) = await _setup(_Backend());
    final original = controller.policy;
    await expectLater(
      controller.savePolicy(
        original.withDefaultExit(ExitKind.vless, profileId: 'missing'),
      ),
      throwsFormatException,
    );
    expect(controller.policy.defaultExit, ExitKind.direct);
    expect(
      (await controller.repository.loadPolicy()).defaultExit,
      ExitKind.direct,
    );
  });

  test(
    'saving an unsupported Zapret selector preserves the working policy',
    () async {
      final (controller, _) = await _setup(_Backend());
      final original = controller.policy;
      final invalid = createPath(
        name: 'IP-only Zapret',
        conditions: [const Condition(ConditionKind.ip, '192.0.2.1')],
        exit: ExitKind.direct,
        priority: 30,
        zapret: true,
      );
      await expectLater(
        controller.savePolicy(
          original.copyWith(paths: [...original.paths, invalid]),
        ),
        throwsFormatException,
      );
      expect(controller.policy.paths.length, original.paths.length);
    },
  );

  test(
    'connection starts selected Zapret domains and stops them on disconnect',
    () async {
      final backend = _Backend();
      final (controller, zapret) = await _setup(backend);
      await controller.connect();
      expect(controller.status, ConnectionStatus.connected);
      expect(zapret.lastPlan!.domains, ['discord.com']);
      expect(zapret.lastBoundToPhysicalInterface, isTrue);
      expect(zapret.startCount, 1);
      await controller.disconnect();
      expect(controller.status, ConnectionStatus.disconnected);
      expect(zapret.stopCount, 1);
      expect(backend.disconnectCount, 1);
    },
  );

  test('failed Xray start stops the selected Zapret process', () async {
    final (controller, zapret) = await _setup(_Backend(fail: true));
    await controller.connect();
    expect(controller.status, ConnectionStatus.error);
    expect(zapret.startCount, 1);
    expect(zapret.stopCount, 1);
  });

  test('Xray validation must succeed before starting Zapret', () async {
    final validation = Completer<void>();
    final backend = _Backend(validationGate: validation);
    final (controller, zapret) = await _setup(backend);
    addTearDown(controller.dispose);
    final pending = controller.connect();
    await Future<void>.delayed(Duration.zero);
    expect(controller.status, ConnectionStatus.preparing);
    expect(zapret.startCount, 0);
    validation.completeError(StateError('Xray rejected the configuration.'));
    await pending;
    expect(controller.status, ConnectionStatus.error);
    expect(controller.error, 'Xray rejected the configuration.');
    expect(zapret.startCount, 0);
    expect(backend.connectCount, 0);
    expect(controller.cleanupRequired, isFalse);
  });

  test(
    'Failed startup rollback prevents Connect until cleanup succeeds',
    () async {
      final backend = _Backend(fail: true)..failDisconnect = true;
      final (controller, zapret) = await _setup(backend);
      addTearDown(controller.dispose);
      await controller.connect();
      expect(controller.status, ConnectionStatus.error);
      expect(controller.error, contains('Xray failed Cleanup failed:'));
      expect(controller.cleanupRequired, isTrue);
      expect(zapret.stopCount, 1);

      await controller.connect();
      expect(backend.connectCount, 1);
      expect(zapret.startCount, 1);
      backend.failDisconnect = false;
      await controller.disconnect();
      expect(controller.status, ConnectionStatus.disconnected);
      expect(controller.cleanupRequired, isFalse);
      await controller.connect();
      expect(backend.connectCount, 2);
    },
  );

  test(
    'Connect does not require Zapret when an earlier Direct path shadows it',
    () async {
      final backend = _Backend();
      final (controller, zapret) = await _setup(backend);
      addTearDown(controller.dispose);
      controller.zapretInstalled = null;
      await controller.savePolicy(
        controller.policy.copyWith(
          paths: [
            ...controller.policy.paths,
            createPath(
              name: 'Direct Discord takes priority',
              conditions: const [
                Condition(ConditionKind.domainSuffix, 'discord.com'),
              ],
              exit: ExitKind.direct,
              priority: 5,
            ),
          ],
        ),
      );
      await controller.connect();
      expect(controller.status, ConnectionStatus.connected);
      expect(backend.connectCount, 1);
      expect(zapret.startCount, 0);
      await controller.disconnect();
    },
  );

  test('a missing physical route for Zapret prevents Xray startup', () async {
    final backend = _Backend();
    final (controller, zapret) = await _setup(
      backend,
      zapretManager: _ZapretWithoutPhysicalRoute(),
    );
    addTearDown(controller.dispose);
    await controller.connect();
    expect(controller.status, ConnectionStatus.error);
    expect(controller.error, contains('physical IPv4 route'));
    expect(backend.connectCount, 0);
    expect(zapret.activeStrategy, isNull);
  });

  test('Zapret update serializes Connect and requires an explicit replacement strategy', () async {
    final backend = _Backend();
    final manager = _PendingZapretUpdate();
    final (controller, _) = await _setup(backend, zapretManager: manager);
    addTearDown(controller.dispose);
    controller.zapretLatest = const ZapretRelease(
      version: '1.11.0',
      sha256:
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    );
    final update = controller.installZapret();
    await manager.started.future;
    try {
      expect(await controller.repository.loadZapretStrategy(), 'general.bat');
      await controller.connect();
      expect(backend.connectCount, 0);
      expect(manager.startCount, 0);
    } finally {
      manager.finish.complete();
      await update;
    }

    expect(controller.zapretInstalled, '1.11.0');
    expect(controller.selectedZapretStrategy, isNull);
    expect(await controller.repository.loadZapretStrategy(), 'general.bat');
    final restarted = AppController(
      repository: controller.repository,
      backend: backend,
      zapretManager: manager,
      xrayInstaller: MemoryXrayInstaller(),
    );
    addTearDown(restarted.dispose);
    await restarted.initialize();
    expect(restarted.selectedZapretStrategy, isNull);
    await restarted.connect();
    expect(restarted.status, ConnectionStatus.error);
    expect(backend.connectCount, 0);
    await restarted.selectZapretVersion('1.10.4');
    expect(await controller.repository.loadZapretVersion(), '1.10.4');
    await restarted.initialize();
    expect(restarted.zapretInstalled, '1.10.4');
    await restarted.connect();
    expect(restarted.status, ConnectionStatus.connected);
    expect(manager.activeStrategy, 'general.bat');
    await restarted.disconnect();
    await restarted.selectZapretVersion('1.11.0');
    await restarted.selectZapretStrategy('general (New).bat');
    await restarted.connect();
    expect(restarted.status, ConnectionStatus.connected);
    expect(manager.activeStrategy, 'general (New).bat');
    await restarted.disconnect();
  });
}
