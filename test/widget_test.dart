import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/app_controller.dart';
import 'package:uni_vpn_client/application/backend.dart';
import 'package:uni_vpn_client/application/repository.dart';
import 'package:uni_vpn_client/application/zapret_manager.dart';
import 'package:uni_vpn_client/application/zapret_strategy_test.dart';
import 'package:uni_vpn_client/application/xray_installer.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/profile.dart';
import 'package:uni_vpn_client/ui/app.dart';
import 'package:uni_vpn_client/domain/zapret_release.dart';

class FakeBackend implements VpnBackend {
  int disconnectCount = 0;
  @override
  Stream<String> get unexpectedExits => const Stream<String>.empty();
  @override
  Future<void> prepare() async {}
  @override
  Future<void> connect(Map<String, Object?> configuration) async {}
  @override
  Future<void> disconnect() async {
    disconnectCount++;
  }
}

class _NoopZapretProbe implements ZapretProbe {
  @override
  Future<Duration?> check(ZapretTarget target) async => null;
}

class _StrategyTesterStub extends ZapretStrategyTester {
  _StrategyTesterStub(MemoryZapretManager manager)
    : super(manager: manager, probe: _NoopZapretProbe());

  int calls = 0;

  @override
  Future<ZapretTestReport> testAll({
    required String version,
    required List<String> strategies,
    void Function(String)? onProgress,
    bool Function()? shouldStop,
  }) async {
    calls++;
    return const ZapretTestReport(
      baseline: {ZapretTarget.discord: null, ZapretTarget.youtube: null},
      results: [
        ZapretStrategyResult(
          strategy: 'general.bat',
          checks: {
            ZapretTarget.discord: Duration(milliseconds: 10),
            ZapretTarget.youtube: Duration(milliseconds: 10),
          },
        ),
      ],
    );
  }
}

void main() {
  testWidgets('graph editor saves a named service group path', (tester) async {
    final repository = MemoryRepository();
    final controller = AppController(
      repository: repository,
      backend: FakeBackend(),
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Graph'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add path').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Path name'),
      'Videos',
    );
    await tester.tap(find.text('Exact domain').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Service group').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discord').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('YouTube').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save path'));
    await tester.pumpAndSettle();
    final selector = analyzePath(repository.policy.paths.single).selector;
    expect(selector.conditions.single.kind, ConditionKind.serviceGroup);
    expect(selector.conditions.single.value, 'youtube');
    expect(find.text('service:YouTube'), findsOneWidget);
  });

  testWidgets('settings tests strategies and shows the chosen result', (
    tester,
  ) async {
    final zapret = MemoryZapretManager()
      ..installed = '1.10.4'
      ..availableStrategies = ['general.bat'];
    final strategyTester = _StrategyTesterStub(zapret);
    final controller = AppController(
      repository: MemoryRepository(),
      backend: FakeBackend(),
      zapretManager: zapret,
      zapretStrategyTester: strategyTester,
      xrayInstaller: MemoryXrayInstaller(),
    );
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Settings'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -800));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Test all strategies'));
    await tester.tap(find.text('Test all strategies'));
    await tester.pumpAndSettle();
    expect(
      find.text('Selected best observed strategy: general.bat'),
      findsOneWidget,
    );
    expect(strategyTester.calls, 1);
  });

  testWidgets('settings installs verified Xray without a terminal', (
    tester,
  ) async {
    final installer = MemoryXrayInstaller();
    final controller = AppController(
      repository: MemoryRepository(),
      backend: FakeBackend(),
      zapretManager: MemoryZapretManager(),
      xrayInstaller: installer,
    );
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Settings'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -450));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Install verified Xray core'));
    await tester.pumpAndSettle();
    expect(installer.installCount, 1);
    expect(find.text('Verified Xray v26.10.31 installed'), findsOneWidget);
  });

  testWidgets('default VLESS route saves the chosen profile', (tester) async {
    final first = parseVlessUri(
      'vless://123e4567-e89b-12d3-a456-426614174000@one.example.com:443?security=reality&sni=front.example.com&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=abcd&fp=chrome&type=tcp#First',
    );
    final second = parseVlessUri(
      'vless://123e4567-e89b-12d3-a456-426614174001@two.example.com:443?security=reality&sni=front.example.com&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=abcd&fp=chrome&type=tcp#Second',
    );
    final repository = MemoryRepository()..profiles = [first, second];
    final controller = AppController(
      repository: repository,
      backend: FakeBackend(),
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Graph'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default: direct'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Direct').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('VLESS proxy').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Proxy profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(repository.policy.defaultExit, ExitKind.vless);
    expect(repository.policy.defaultProfileId, second.id);
  });

  testWidgets('default exit changes through the graph editor', (tester) async {
    final repository = MemoryRepository();
    final controller = AppController(
      repository: repository,
      backend: FakeBackend(),
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Graph'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default: direct'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Direct').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Block').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(repository.policy.defaultExit, ExitKind.block);
    expect(find.text('Default: block'), findsOneWidget);
  });

  testWidgets('editing a disabled path keeps it disabled', (tester) async {
    final path = createPath(
      name: 'Paused site',
      conditions: [const Condition(ConditionKind.domain, 'paused.example.com')],
      exit: ExitKind.direct,
      priority: 10,
    ).copyWith(enabled: false);
    final repository = MemoryRepository()
      ..policy = RoutingPolicy(paths: [path]);
    final controller = AppController(
      repository: repository,
      backend: FakeBackend(),
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Graph'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paused site'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save path'));
    await tester.pumpAndSettle();
    expect(repository.policy.paths.single.enabled, isFalse);
    expect(repository.policy.paths.single.id, path.id);
  });

  testWidgets('path actions reorder and delete the persisted graph', (
    tester,
  ) async {
    RoutePath path(String name, int priority) => createPath(
      name: name,
      conditions: [Condition(ConditionKind.domain, '$name.example.com')],
      exit: ExitKind.direct,
      priority: priority,
    );
    final first = path('First', 10);
    final second = path('Second', 20);
    final repository = MemoryRepository()
      ..policy = RoutingPolicy(paths: [first, second]);
    final controller = AppController(
      repository: repository,
      backend: FakeBackend(),
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Graph'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actions for Second'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move up'));
    await tester.pumpAndSettle();
    expect(
      repository.policy.paths
          .firstWhere((item) => item.id == second.id)
          .priority,
      10,
    );
    expect(
      repository.policy.paths
          .firstWhere((item) => item.id == first.id)
          .priority,
      20,
    );

    await tester.tap(find.byTooltip('Actions for Second'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete path'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repository.policy.paths.length, 2);
    await tester.tap(find.byTooltip('Actions for Second'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete path'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(repository.policy.paths.map((item) => item.id), [first.id]);
  });

  testWidgets('route diagnostics show the selected policy path', (
    tester,
  ) async {
    final path = createPath(
      name: 'Example route',
      conditions: [const Condition(ConditionKind.domain, 'example.com')],
      exit: ExitKind.block,
      priority: 10,
    );
    final repository = MemoryRepository()
      ..policy = RoutingPolicy(paths: [path]);
    final controller = AppController(
      repository: repository,
      backend: FakeBackend(),
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Settings'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -1000));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Domain'),
      'example.com',
    );
    await tester.drag(find.byType(ListView).last, const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inspect route'));
    await tester.pumpAndSettle();
    expect(find.text('Example route → block · priority 10'), findsOneWidget);
  });

  testWidgets('window exit stops app-managed network processes', (
    tester,
  ) async {
    final backend = FakeBackend();
    final zapret = MemoryZapretManager();
    final controller = AppController(
      repository: MemoryRepository(),
      backend: backend,
      zapretManager: zapret,
      xrayInstaller: MemoryXrayInstaller(),
    );
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    final response = await tester.binding.handleRequestAppExit();
    expect(response, AppExitResponse.exit);
    expect(backend.disconnectCount, 1);
    expect(zapret.stopCount, 1);
  });

  testWidgets('settings checks and installs a verified Zapret release', (
    tester,
  ) async {
    final zapret = MemoryZapretManager()
      ..latest = const ZapretRelease(
        version: '1.10.4',
        sha256:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      )
      ..availableStrategies = ['general.bat'];
    final controller = AppController(
      repository: MemoryRepository(),
      backend: FakeBackend(),
      zapretManager: zapret,
      xrayInstaller: MemoryXrayInstaller(),
    );
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Settings'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    expect(find.text('Latest official release: 1.10.4'), findsOneWidget);
    await tester.tap(find.text('Install verified release'));
    await tester.pumpAndSettle();
    expect(find.text('Installed: 1.10.4 · 1 strategies'), findsOneWidget);
  });

  testWidgets('main screen, graph editor, and saved path share one policy', (
    tester,
  ) async {
    final controller = AppController(
      repository: MemoryRepository(),
      backend: FakeBackend(),
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.byKey(const Key('connectionButton')), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Graph'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add path'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Path name'),
      'Example site',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Value'),
      'example.com',
    );
    await tester.tap(find.text('Save path'));
    await tester.pumpAndSettle();
    expect(find.text('Example site'), findsWidgets);

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Home'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 active paths'), findsOneWidget);
  });
}
