import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/app_controller.dart';
import 'package:uni_vpn_client/application/backend.dart';
import 'package:uni_vpn_client/application/repository.dart';
import 'package:uni_vpn_client/application/zapret_manager.dart';
import 'package:uni_vpn_client/application/xray_installer.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/profile.dart';

class _Backend implements VpnBackend {
  _Backend({this.fail = false, this.connectGate});
  final bool fail;
  final Completer<void>? connectGate;
  int disconnectCount = 0;
  final exitEvents = StreamController<String>.broadcast();
  @override
  Stream<String> get unexpectedExits => exitEvents.stream;
  @override
  Future<void> connect(Map<String, Object?> configuration) async {
    if (connectGate != null) await connectGate!.future;
    if (fail) throw StateError('Xray failed');
  }

  @override
  Future<void> disconnect() async {
    disconnectCount++;
  }
}

Future<(AppController, MemoryZapretManager)> _setup(_Backend backend) async {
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
  final zapret = MemoryZapretManager()
    ..installed = '1.10.4'
    ..availableStrategies = ['general.bat'];
  final controller = AppController(
    repository: repository,
    backend: backend,
    zapretManager: zapret,
    xrayInstaller: MemoryXrayInstaller(),
  );
  await controller.initialize();
  return (controller, zapret);
}

void main() {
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
        name: 'Exact Discord',
        conditions: [const Condition(ConditionKind.domain, 'discord.com')],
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
}
