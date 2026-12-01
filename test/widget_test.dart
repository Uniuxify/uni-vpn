import 'dart:async';
import 'dart:ui' show AppExitResponse;
import 'dart:typed_data';

import 'package:flutter/services.dart' show LogicalKeyboardKey, MethodChannel;

import 'package:uni_vpn_client/application/geodata_loader.dart';
import 'package:uni_vpn_client/application/geodata_loader_io.dart';
import 'package:uni_vpn_client/domain/geodata.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:uni_vpn_client/application/app_controller.dart';
import 'package:uni_vpn_client/application/backend.dart';
import 'package:uni_vpn_client/application/repository.dart';
import 'package:uni_vpn_client/application/rule_data_validator.dart';
import 'package:uni_vpn_client/application/subscription_client.dart';
import 'package:uni_vpn_client/application/zapret_manager.dart';
import 'package:uni_vpn_client/application/zapret_strategy_test.dart';
import 'package:uni_vpn_client/application/xray_installer.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/profile.dart';
import 'package:uni_vpn_client/domain/zapret_plan.dart';
import 'package:uni_vpn_client/ui/app.dart';
import 'package:uni_vpn_client/domain/zapret_release.dart';

class _CategoryChecks implements RuleDataValidator {
  final requests = <(Condition, Completer<void>)>[];

  @override
  Future<void> validate(RoutingPolicy policy) {
    final condition = analyzePath(policy.paths.single)
        .selector
        .conditions
        .single;
    final result = Completer<void>();
    requests.add((condition, result));
    return result.future;
  }
}

class FakeBackend implements VpnBackend {
  FakeBackend({this.starting, this.stopping});

  final Future<void>? starting;
  final Future<void>? stopping;
  int disconnectCount = 0;
  int connectCount = 0;
  bool failDisconnect = false;
  @override
  Stream<String> get unexpectedExits => const Stream<String>.empty();
  @override
  Future<void> prepare() async {}
  @override
  Future<void> connect(
    Map<String, Object?> configuration, {
    Future<void> Function()? beforeNetworking,
  }) async {
    if (beforeNetworking != null) await beforeNetworking();
    connectCount++;
    if (starting != null) await starting;
  }

  @override
  Future<void> disconnect() async {
    disconnectCount++;
    if (stopping != null) await stopping;
    if (failDisconnect) throw StateError('Cleanup is incomplete.');
  }
}

class _GeoDataStub implements GeoDataLoader {
  Future<void>? waiting;

  @override
  Future<GeoDataSource> source({required bool pinnedInstalled}) async =>
      GeoDataSource.comparison;

  @override
  Future<GeoDataSnapshot> load(RoutingPolicy policy) async {
    await waiting;
    List<int> field(int n, List<int> bytes) => [
      n * 8 + 2,
      bytes.length,
      ...bytes,
    ];
    final bytes = Uint8List.fromList(
      field(1, [
        ...field(1, 'TEST'.codeUnits),
        ...field(2, [8, 2, ...field(2, 'example.com'.codeUnits)]),
      ]),
    );
    return GeoDataSnapshot(
      sites: {'test': GeoSiteCategory.read(bytes, 'test')!},
      note: 'Test dataset loaded.',
    );
  }
}

class _TestZapretManager extends MemoryZapretManager {
  bool hasOtherInstance = true;

  @override
  Future<void> prepareStrategyTests() async {
    if (hasOtherInstance) {
      throw StateError(
        'Stop the other Zapret instance before testing strategies.',
      );
    }
  }
}

class _TestZapretProbe implements ZapretProbe {
  _TestZapretProbe(this.manager);

  final MemoryZapretManager manager;
  int checks = 0;
  Future<void>? Function(int check)? pauseAt;

  @override
  Future<Duration?> check(ZapretTarget target) async {
    checks++;
    final pending = pauseAt?.call(checks);
    if (pending != null) await pending;
    return manager.activeStrategy == null
        ? null
        : const Duration(milliseconds: 10);
  }
}

class _DetailedTestZapretProbe extends _TestZapretProbe
    implements DetailedZapretProbe {
  _DetailedTestZapretProbe(super.manager);

  @override
  Future<List<ZapretCheck>> checkDetails(ZapretTarget target) async {
    final elapsed = await check(target);
    return [
      ZapretCheck('${target.name} endpoint', elapsed == null ? 'Timed out' : 'HTTP 200', elapsed),
      const ZapretCheck('Ping', 'No reply', null, ping: true),
    ];
  }
}

void main() {
  testWidgets('Android Home connects and disconnects through its backend', (
    tester,
  ) async {
    final backend = FakeBackend();
    final controller = AppController(
      repository: MemoryRepository(),
      backend: backend,
      isAndroid: true,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));

    await tester.tap(find.byKey(const Key('connectionButton')));
    await tester.pumpAndSettle();
    expect(backend.connectCount, 1);
    expect(find.text('Connected'), findsOneWidget);
    await tester.tap(find.byKey(const Key('connectionButton')));
    await tester.pumpAndSettle();
    expect(backend.disconnectCount, 1);
    expect(find.text('Disconnected'), findsOneWidget);
  });

  testWidgets('Connection control announces a single actionable label', (
    tester,
  ) async {
    final backend = FakeBackend();
    final controller = AppController(
      repository: MemoryRepository(),
      backend: backend,
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));

    final connect = find.semantics.byLabel('Connect VPN');
    expect(connect, findsOne);
    expect(find.semantics.byLabel('Connect'), findsNothing);
    tester.semantics.tap(connect);
    await tester.pumpAndSettle();
    expect(backend.connectCount, 1);
    expect(find.text('Connected'), findsOneWidget);
    expect(
      find.semantics.byLabel('Connected'),
      isSemantics(label: 'Connected', isLiveRegion: true),
    );

    final disconnect = find.semantics.byLabel('Disconnect VPN');
    expect(disconnect, findsOne);
    expect(find.semantics.byLabel('Disconnect'), findsNothing);
    tester.semantics.tap(disconnect);
    await tester.pumpAndSettle();
    expect(backend.disconnectCount, 1);
    expect(find.text('Disconnected'), findsOneWidget);
  });

  testWidgets(
    'Category blur checks installed data and discards stale results',
    (tester) async {
      final checks = _CategoryChecks();
      final repository = MemoryRepository();
      final controller = AppController(
        repository: repository,
        backend: FakeBackend(),
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
        ruleDataValidator: checks,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await tester.pumpWidget(UniVpnApp(controller: controller));
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Routing'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add path'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Path name'),
        'Categories',
      );
      await tester.tap(find.byType(DropdownButtonFormField<ConditionKind>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Geosite').last);
      await tester.pumpAndSettle();
      final value = find.widgetWithText(TextField, 'Value');
      final save = find.widgetWithText(FilledButton, 'Save path');
      Future<void> blur() async {
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
      }

      await tester.enterText(value, 'missing-category');
      await tester.pump();
      expect(checks.requests, isEmpty);
      await blur();
      expect(checks.requests, hasLength(1));
      expect(checks.requests.single.$1.value, 'missing-category');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      checks.requests.single.$2.completeError(
        const FormatException('Unknown category.'),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(value).decoration?.errorText,
        'Unknown category.',
      );
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.widget<FilledButton>(save).onPressed, isNull);

      await tester.enterText(value, 'outdated');
      await blur();
      await tester.enterText(value, 'twitch');
      checks.requests[1].$2.completeError(
        const FormatException('Outdated response.'),
      );
      await tester.pump();
      expect(find.text('Outdated response.'), findsNothing);
      await blur();
      expect(checks.requests.last.$1.value, 'twitch');
      checks.requests.last.$2.complete();
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      expect(repository.policy.paths, isEmpty);
    },
  );

  testWidgets('Two sites share an editable Zapret node and its proxy exit', (
    tester,
  ) async {
    final proxy = parseVlessUri(
      'vless://123e4567-e89b-12d3-a456-426614174000@vpn.example.com:443?security=reality&sni=front.example.com&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA#Test proxy',
    );
    final repository = MemoryRepository()
      ..profiles = [proxy]
      ..policy = RoutingPolicy(
        paths: [
          for (final (index, site) in ['Video', 'Chat'].indexed)
            createPath(
              name: site,
              conditions: [
                Condition(
                  index == 0
                      ? ConditionKind.domain
                      : ConditionKind.domainSuffix,
                  'site$index.example',
                ),
              ],
              exit: ExitKind.direct,
              priority: index,
            ),
        ],
      );
    final controller = AppController(
      repository: repository,
      backend: FakeBackend(),
      zapretManager: MemoryZapretManager()
        ..installed = '1.10.4'
        ..availableStrategies = ['general.bat'],
      xrayInstaller: MemoryXrayInstaller(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Routing'),
      ),
    );
    await tester.pumpAndSettle();
    final addNode = find.text('Add Zapret node');
    await tester.ensureVisible(addNode);
    await tester.tap(addNode);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Zapret node name'),
      'Shared Zapret',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Zapret node'));
    await tester.pumpAndSettle();
    expect(repository.policy.zapretNodes.single.name, 'Shared Zapret');
    final expand = find.byTooltip('Expand graph');
    await tester.scrollUntilVisible(
      expand,
      -220,
      scrollable: find
          .descendant(
            of: find.byType(ListView).first,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await Scrollable.ensureVisible(tester.element(expand), alignment: .35);
    await tester.pumpAndSettle();
    await tester.tap(expand);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Fit graph'));
    await tester.pumpAndSettle();
    for (final site in ['Video', 'Chat']) {
      await tester.tap(find.byTooltip('Reconnect $site'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Connect to Shared Zapret'));
      await tester.pumpAndSettle();
    }
    final shared = repository.policy.zapretNodes.single;
    expect(
      repository.policy.paths.map((path) => analyzePath(path).processor?.id),
      [shared.id, shared.id],
    );
    expect(find.text('Shared Zapret'), findsOneWidget);
    expect(ZapretPlan.fromPolicy(repository.policy)?.domains, [
      '^site0.example',
      'site1.example',
    ]);

    await tester.tap(find.byTooltip('Reconnect Shared Zapret'));
    await tester.pumpAndSettle();
    final block = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == 'Connect to Block',
    );
    expect(tester.widget<IconButton>(block).onPressed, isNull);
    await tester.tap(find.byTooltip('Connect to Proxy: Test proxy'));
    await tester.pumpAndSettle();
    expect(
      repository.policy.paths.map((path) => analyzePath(path).exit.profileId),
      [proxy.id, proxy.id],
    );
    expect(repository.policy.zapretNodes.single.exit, ExitKind.vless);

    await tester.pageBack();
    await tester.pumpAndSettle();
    final nodeTile = find.widgetWithText(ListTile, 'Shared Zapret');
    await tester.scrollUntilVisible(
      nodeTile,
      180,
      maxScrolls: 8,
      scrollable: find.byType(Scrollable).first,
    );
    final nodeName = find.descendant(
      of: nodeTile,
      matching: find.text('Shared Zapret'),
    );
    Focus.of(tester.element(nodeName)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final editor = find.widgetWithText(AlertDialog, 'Edit Zapret node');
    expect(editor, findsOneWidget);
    await tester.tap(
      find.descendant(
        of: editor,
        matching: find.byType(DropdownButtonFormField<ExitKind>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Direct').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Zapret node'));
    await tester.pumpAndSettle();
    expect(repository.policy.zapretNodes.single.id, shared.id);
    expect(repository.policy.paths.map((path) => analyzePath(path).exit.exit), [
      ExitKind.direct,
      ExitKind.direct,
    ]);
  });

  testWidgets('essential controls fit a short scaled Windows viewport', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.5;
    tester.view.physicalSize = const Size(552, 675);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final controller = AppController(
      repository: MemoryRepository(),
      backend: FakeBackend(),
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    final power = find.byKey(const Key('connectionButton'));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(power);
    await tester.pumpAndSettle();
    await tester.tap(power);
    await tester.pumpAndSettle();
    expect(find.text('Connected'), findsOneWidget);
    await tester.tap(power);
    await tester.pumpAndSettle();
    expect(find.text('Disconnected'), findsOneWidget);

    final graph = find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Routing'),
    );
    await tester.tap(graph);
    await tester.pumpAndSettle();
    Future<void> scrollTo(Finder target) async {
      final list = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(target, 180, scrollable: list);
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(target), alignment: .4);
      await tester.pumpAndSettle();
    }

    final addPath = find.text('Add path');
    await scrollTo(addPath);
    await tester.tap(addPath);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Path name'), findsOneWidget);
    final save = find.text('Save path');
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    expect(save.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    final settings = find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Settings'),
    );
    await tester.tap(settings);
    await tester.pumpAndSettle();
    final subscription = find.widgetWithText(
      TextField,
      'HTTPS subscription URL',
    );
    await scrollTo(subscription);
    expect(subscription.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'Diagnostics resolve a loaded geosite category and invalidate stale results',
    (tester) async {
      final geoData = _GeoDataStub();
      final path = createPath(
        name: 'Category route',
        conditions: [const Condition(ConditionKind.geosite, 'test')],
        exit: ExitKind.direct,
        priority: 0,
      );
      final repository = MemoryRepository()
        ..policy = RoutingPolicy(paths: [path]);
      final controller = AppController(
        repository: repository,
        backend: FakeBackend(),
        geoDataLoader: geoData,
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await tester.pumpWidget(UniVpnApp(controller: controller));
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Routing'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).last, const Offset(0, -1000));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Domain'),
        'www.example.com',
      );
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Inspect route'));
      await tester.pumpAndSettle();
      expect(find.text('Category route → direct'), findsOneWidget);
      expect(find.text('Test dataset loaded.'), findsOneWidget);
      await controller.moveCanvasNode('pc', const NodePosition(1, 2));
      await tester.pumpAndSettle();
      expect(
        find.text('Policy changed. Inspect the destination again.'),
        findsOneWidget,
      );

      final validation = Completer<void>();
      geoData.waiting = validation.future;
      await tester.tap(find.text('Inspect route'));
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(TextField, 'Domain'),
        'different.test',
      );
      validation.complete();
      await tester.pumpAndSettle();
      expect(find.text('Category route → direct'), findsNothing);
      expect(find.text('Other → direct'), findsNothing);

      await tester.tap(find.text('Inspect route'));
      await tester.pumpAndSettle();
      expect(find.text('Other → direct'), findsOneWidget);
    },
  );
  testWidgets(
    'Routing validates fields on blur and selects the latest proxy profile',
    (tester) async {
      final first = parseVlessUri(
        'vless://00000000-0000-4000-8000-000000000001@first.example:443?security=reality&pbk=first&sni=first.example#First',
      );
      final latest = parseVlessUri(
        'vless://00000000-0000-4000-8000-000000000002@latest.example:443?security=reality&pbk=latest&sni=latest.example#Latest',
      );
      final repository = MemoryRepository()..profiles = [first, latest];
      final controller = AppController(
        repository: repository,
        backend: FakeBackend(),
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await tester.pumpWidget(UniVpnApp(controller: controller));
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Routing'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Add path'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add path'));
      await tester.pumpAndSettle();
      final name = find.widgetWithText(TextField, 'Path name');
      final value = find.widgetWithText(TextField, 'Value');
      final save = find.widgetWithText(FilledButton, 'Save path');
      await tester.enterText(name, 'My proxy route');
      await tester.enterText(value, 'https://');
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid exact domain.'), findsNothing);
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.tap(name);
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid exact domain.'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await tester.enterText(value, 'example.com');
      await tester.tap(name);
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid exact domain.'), findsNothing);
      expect(find.text('Conditions · any can match'), findsOneWidget);
      await tester.tap(find.text('Add condition'));
      await tester.pumpAndSettle();
      final kind = find.byType(DropdownButtonFormField<ConditionKind>).last;
      await tester.ensureVisible(kind);
      await tester.tap(kind);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exact domain').last);
      await tester.pumpAndSettle();
      await tester.enterText(value.last, 'other.example');
      await tester.pumpAndSettle();
      final exit = find.widgetWithText(
        DropdownButtonFormField<ExitKind>,
        'Exit',
      );
      await tester.ensureVisible(exit);
      await tester.tap(exit);
      await tester.pumpAndSettle();
      await tester.tap(find.text('VLESS proxy').last);
      await tester.pumpAndSettle();
      final profile = find.widgetWithText(
        DropdownButtonFormField<String>,
        'Proxy profile',
      );
      expect(
        tester.widget<DropdownButtonFormField<String>>(profile).initialValue,
        latest.id,
      );
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(
        analyzePath(repository.policy.paths.single).exit.profileId,
        latest.id,
      );
      expect(
        analyzePath(repository.policy.paths.single).selector.conditions
            .map((item) => item.value),
        ['example.com', 'other.example'],
      );
    },
  );
  testWidgets('Routing explains overlaps and shadowed paths without editing', (
    tester,
  ) async {
    final broad = createPath(
      name: 'Broad',
      conditions: [const Condition(ConditionKind.domainSuffix, 'example.com')],
      exit: ExitKind.block,
      priority: 0,
    );
    final narrow = createPath(
      name: 'Narrow',
      conditions: [const Condition(ConditionKind.domain, 'www.example.com')],
      exit: ExitKind.direct,
      priority: 1,
    );
    final partial = createPath(
      name: 'Partial',
      conditions: const [
        Condition(ConditionKind.domain, 'chat.example.com'),
        Condition(ConditionKind.domain, 'other.test'),
      ],
      exit: ExitKind.direct,
      priority: 2,
    );
    final repository = MemoryRepository()
      ..policy = RoutingPolicy(paths: [broad, narrow, partial]);
    final controller = AppController(
      repository: repository,
      backend: FakeBackend(),
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Routing'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.dragFrom(
      tester.getTopLeft(find.byType(ListView).last) + const Offset(5, 50),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Shadowed by Broad: this path cannot win.'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Overlaps Broad, which comes first.'),
      findsOneWidget,
    );
    expect(repository.policy.paths.map((p) => p.id), [
      broad.id,
      narrow.id,
      partial.id,
    ]);
  });
  testWidgets('The main control retries failed cleanup before reconnecting', (
    tester,
  ) async {
    final backend = FakeBackend();
    final controller = AppController(
      repository: MemoryRepository(),
      backend: backend,
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    final power = find.byKey(const Key('connectionButton'));
    await tester.tap(power);
    await tester.pumpAndSettle();
    expect(find.text('Connected'), findsOneWidget);
    backend.failDisconnect = true;
    await tester.tap(power);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: power, matching: find.text('Retry cleanup')),
      findsOneWidget,
    );
    backend.failDisconnect = false;
    await tester.tap(power);
    await tester.pumpAndSettle();
    expect(backend.disconnectCount, 2);
    expect(backend.connectCount, 1);
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.text('Retry cleanup'), findsNothing);
  });
  testWidgets(
    'Expanded graph uses available height and supports zoom and return',
    (tester) async {
      final controller = AppController(
        repository: MemoryRepository(),
        backend: FakeBackend(),
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await tester.pumpWidget(UniVpnApp(controller: controller));
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Routing'),
        ),
      );
      await tester.pumpAndSettle();
      final compactHeight = tester
          .getSize(find.byType(InteractiveViewer))
          .height;
      await tester.tap(find.byTooltip('Expand graph'));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(InteractiveViewer)).height,
        greaterThan(compactHeight + 100),
      );
      final node = find.byKey(const ValueKey('canvas-node:pc'));
      final before = tester.getRect(node);
      await tester.tap(find.byTooltip('Zoom in'));
      await tester.pumpAndSettle();
      expect(tester.getRect(node).width, closeTo(before.width * 1.25, .01));
      await tester.tap(find.byTooltip('Zoom out'));
      await tester.pumpAndSettle();
      expect(tester.getRect(node).width, closeTo(before.width, .01));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Expand graph'), findsOneWidget);
      expect(find.text('Add path'), findsOneWidget);
    },
  );
  testWidgets('settings edit and delete a saved profile', (tester) async {
    final profile = parseVlessUri(
      'vless://123e4567-e89b-12d3-a456-426614174000@vpn.example.com:443?security=reality&sni=front.example.com&pbk=public-key&sid=abcd&fp=chrome&type=tcp#Old',
    );
    final repository = MemoryRepository()..profiles = [profile];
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
    await tester.tap(find.byTooltip('Edit Old'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Profile name'),
      'Edited',
    );
    await tester.ensureVisible(find.text('Save profile'));
    await tester.tap(find.text('Save profile'));
    await tester.pumpAndSettle();
    expect(repository.profiles.single.id, profile.id);
    expect(repository.profiles.single.name, 'Edited');
    await tester.tap(find.byTooltip('Delete Edited'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(repository.profiles, isEmpty);
  });

  testWidgets('settings imports and stores a subscription through the form', (
    tester,
  ) async {
    const url = 'https://subscription.example.com/fixture';
    final requests = <Uri>[];
    final subscription = SubscriptionClient(
      client: MockClient((request) async {
        requests.add(request.url);
        return http.Response(
          'vless://123e4567-e89b-12d3-a456-426614174000@vpn.example.com:443?security=reality&sni=front.example.com&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=abcd&fp=chrome&type=tcp#Imported%20VPS',
          200,
        );
      }),
    );
    final repository = MemoryRepository();
    final controller = AppController(
      repository: repository,
      backend: FakeBackend(),
      subscriptionClient: subscription,
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    addTearDown(subscription.close);
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Settings'),
      ),
    );
    await tester.pumpAndSettle();

    final input = find.widgetWithText(TextField, 'HTTPS subscription URL');
    await tester.ensureVisible(input);
    await tester.enterText(input, url);
    final submit = find.text('Import subscription');
    await tester.ensureVisible(submit);
    await tester.runAsync(() async {
      await tester.tap(submit);
      for (var attempt = 0; controller.busy && attempt < 200; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(requests, [Uri.parse(url)]);
    expect(controller.busy, isFalse);
    expect(find.text('Imported 1 subscription profiles.'), findsOneWidget);
    expect(await repository.loadSubscriptionUrl(), url);
    expect((await repository.loadProfiles()).single.name, 'Imported VPS');
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Home'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Connect'), findsOneWidget);
  });

  testWidgets('settings create a manual VLESS profile without a link', (
    tester,
  ) async {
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
        matching: find.text('Settings'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enter profile manually'));
    await tester.pumpAndSettle();
    Future<void> fill(String label, String value) async {
      final input = find.widgetWithText(TextField, label);
      await tester.ensureVisible(input);
      await tester.enterText(input, value);
      await tester.pumpAndSettle();
    }

    await fill('Profile name', 'Manual VPS');
    await fill('Server address', 'vpn.example.com');
    await fill('Port', '443');
    await fill('VLESS user ID (UUID)', '123e4567-e89b-12d3-a456-426614174000');
    await fill('REALITY server name (SNI)', 'front.example.com');
    await fill('REALITY public key', 'public-key');
    await fill('REALITY short ID', 'abcd');
    await tester.ensureVisible(find.text('Save profile'));
    await tester.tap(find.text('Save profile'));
    await tester.pumpAndSettle();
    expect(repository.profiles.single.name, 'Manual VPS');
    expect(repository.profiles.single.endpoint, 'vpn.example.com:443');
    expect(
      repository.profiles.single.userId,
      '123e4567-e89b-12d3-a456-426614174000',
    );
  });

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
        matching: find.text('Routing'),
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

  testWidgets(
    'Settings blocks an unsafe Zapret test and saves a valid result',
    (tester) async {
      final zapret = _TestZapretManager()
        ..installed = '1.10.4'
        ..availableStrategies = ['general.bat'];
      final probe = _DetailedTestZapretProbe(zapret);
      final repository = MemoryRepository();
      final controller = AppController(
        repository: repository,
        backend: FakeBackend(),
        zapretManager: zapret,
        zapretStrategyTester: ZapretStrategyTester(
          manager: zapret,
          probe: probe,
        ),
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
      Future<void> runStrategyTest() async {
        final button = find.text('Test all strategies');
        await tester.ensureVisible(button);
        await tester.runAsync(() async {
          final finished = Completer<void>();
          void onChanged() {
            if (!controller.zapretBusy && !finished.isCompleted) {
              finished.complete();
            }
          }

          controller.addListener(onChanged);
          try {
            await tester.tap(button);
            await tester.pump();
            await finished.future.timeout(const Duration(seconds: 5));
          } finally {
            controller.removeListener(onChanged);
          }
        });
        await tester.pumpAndSettle();
      }

      await runStrategyTest();
      expect(
        find.text('Stop the other Zapret instance before testing strategies.'),
        findsOneWidget,
      );
      expect(find.byType(SnackBar), findsNothing);
      expect(probe.checks, 0);
      expect(zapret.startCount, 0);
      expect(await repository.loadZapretStrategy(), isNull);
      zapret.hasOtherInstance = false;
      await tester.pageBack();
      await tester.pumpAndSettle();
      await runStrategyTest();
      expect(
        find.text('Selected best observed strategy: general.bat'),
        findsOneWidget,
      );
      final result = find.textContaining(
        'general.bat: Discord 1/1 HTTPS, YouTube 1/1 HTTPS',
      );
      final passed = tester.widget<Text>(result).textSpan! as TextSpan;
      expect(
        (passed.children![1] as TextSpan).style!.color,
        const Color(0xFF83D89A),
      );
      expect(find.text('Discord: general.bat · 1 gained, 0 lost'), findsOneWidget);
      await tester.tap(result);
      await tester.pumpAndSettle();
      expect(find.textContaining('discord endpoint: HTTP 200'), findsOneWidget);
      expect(find.textContaining('Ping: No reply'), findsWidgets);
      expect(probe.checks, 4);
      expect(zapret.stopCount, 1);
      expect(await repository.loadZapretStrategy(), 'general.bat');
    },
  );

  testWidgets('settings installs verified Xray without a terminal', (
    tester,
  ) async {
    const channel = MethodChannel('uni_vpn/app_info');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => '0.1.0+1');
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final installer = MemoryXrayInstaller();
    final controller = AppController(
      repository: MemoryRepository(),
      backend: FakeBackend(),
      zapretManager: MemoryZapretManager(),
      xrayInstaller: installer,
      geoDataLoader: WindowsGeoDataLoader(environment: const {}),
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
    await tester.scrollUntilVisible(
      find.text('Install verified Xray core'),
      250,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Versions'), findsOneWidget);
    expect(find.textContaining('Xray core $xrayVersion'), findsNothing);
    expect(
      find.textContaining('Zapret v${pinnedZapretRelease.version}'),
      findsNothing,
    );
    await tester.tap(find.text('Install verified Xray core'));
    await tester.pumpAndSettle();
    expect(installer.installCount, 1);
    expect(find.text('Xray core $xrayVersion'), findsOneWidget);
    expect(find.text('Uni VPN 0.1.0+1'), findsOneWidget);
    expect(find.text('Versions'), findsOneWidget);
  });

  testWidgets('Zapret shows live results and can be cancelled from Home', (
    tester,
  ) async {
    final zapret = _TestZapretManager()
      ..hasOtherInstance = false
      ..installed = '1.10.4'
      ..availableStrategies = ['general.bat', 'general (B).bat'];
    final releaseProbe = Completer<void>();
    final probe = _TestZapretProbe(zapret)
      ..pauseAt = (check) => check == 2 ? releaseProbe.future : null;
    final backend = FakeBackend();
    final controller = AppController(
      repository: MemoryRepository(),
      backend: backend,
      zapretManager: zapret,
      xrayInstaller: MemoryXrayInstaller(),
      zapretStrategyTester: ZapretStrategyTester(manager: zapret, probe: probe),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    Future<void> advanceFrames() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> navigate(String tab) async {
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(tab),
        ),
      );
      await advanceFrames();
    }

    await navigate('Settings');
    await tester.scrollUntilVisible(
      find.text('Test all strategies'),
      240,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await Scrollable.ensureVisible(
      tester.element(find.text('Test all strategies')),
      alignment: 0.4,
    );
    await advanceFrames();
    await tester.tap(find.text('Test all strategies').hitTestable());
    await advanceFrames();
    expect(find.text('Zapret strategy tests'), findsOneWidget);
    expect(probe.checks, 2);
    final baseline = find.textContaining(
      'Direct baseline: Discord failed, YouTube not tested',
    );
    expect(baseline, findsOneWidget);
    final failed = tester.widget<Text>(baseline).textSpan! as TextSpan;
    expect(
      (failed.children![1] as TextSpan).style!.color,
      const Color(0xFFFF8D8D),
    );
    final cancel = find.widgetWithText(FilledButton, 'Cancel');
    expect(cancel, findsOneWidget);
    expect(
      find.ancestor(of: cancel, matching: find.byType(ListView)),
      findsNothing,
    );
    await tester.pageBack();
    await advanceFrames();
    await navigate('Home');
    expect(find.text('Testing Zapret strategies'), findsOneWidget);
    expect(find.text('Press to cancel'), findsOneWidget);
    await controller.connect();
    expect(backend.connectCount, 0);
    await tester.tap(find.text('Press to cancel'));
    await advanceFrames();
    expect(controller.zapretTestCancelling, isTrue);
    expect(find.textContaining('Cancelling'), findsOneWidget);
    releaseProbe.complete();
    await advanceFrames();
    expect(controller.zapretTestCancelled, isTrue);
    expect(zapret.startCount, 0);
    await tester.tap(find.text('Connect'));
    await advanceFrames();
    expect(backend.connectCount, 1);
    await navigate('Settings');
    await tester.scrollUntilVisible(
      find.text('Test all strategies'),
      240,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Test all strategies'),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('Other saves the chosen proxy profile', (tester) async {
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
        matching: find.text('Routing'),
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

  testWidgets('Other reconnects on the canvas with no explicit paths', (
    tester,
  ) async {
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
        matching: find.text('Routing'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Default: direct'), findsOneWidget);
    await tester.tap(find.byTooltip('Expand graph'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Fit graph'));
    await tester.pumpAndSettle();
    expect(find.text('Other'), findsOneWidget);
    await tester.tap(find.byTooltip('Reconnect Other'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Connect to Block'));
    await tester.pumpAndSettle();
    expect(repository.policy.defaultExit, ExitKind.block);
    expect(repository.policy.paths, isEmpty);
    expect(find.text('Other'), findsOneWidget);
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
        matching: find.text('Routing'),
      ),
    );
    await tester.pumpAndSettle();
    final node = find.descendant(
      of: find.byKey(ValueKey('canvas-node:${analyzePath(path).selector.id}')),
      matching: find.byType(OutlinedButton),
    );
    expect(
      tester.widget<OutlinedButton>(node).style!.foregroundColor!.resolve({}),
      const Color(0xFFBDBDBD),
    );
    await tester.dragFrom(
      tester.getTopLeft(find.byType(ListView).last) + const Offset(5, 50),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paused site'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save path'));
    await tester.pumpAndSettle();
    expect(repository.policy.paths.single.enabled, isFalse);
    expect(repository.policy.paths.single.id, path.id);
  });

  testWidgets(
    'Connected Routing locks policy edits and keeps canvas layout movable',
    (tester) async {
      final path = createPath(
        name: 'Example route',
        conditions: [const Condition(ConditionKind.domain, 'example.test')],
        exit: ExitKind.block,
        priority: 0,
      );
      final repository = MemoryRepository()
        ..policy = RoutingPolicy(paths: [path]);
      final backend = FakeBackend();
      final controller = AppController(
        repository: repository,
        backend: backend,
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.connect();
      expect(controller.status, ConnectionStatus.connected);
      await tester.pumpWidget(UniVpnApp(controller: controller));
      final routing = find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Routing'),
      );
      await tester.tap(routing);
      await tester.pumpAndSettle();
      expect(
        find.text('Disconnect to edit routes. You can still rearrange nodes.'),
        findsOneWidget,
      );
      final addPath = find.widgetWithText(FilledButton, 'Add path');
      expect(tester.widget<FilledButton>(addPath).onPressed, isNull);
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Default: direct'),
            )
            .onPressed,
        isNull,
      );
      final handle = find.byTooltip('Reconnect Example route');
      expect(handle, findsNothing);
      await tester.tap(find.byTooltip('Expand graph'));
      await tester.pumpAndSettle();
      expect(find.text('Routing · Disconnect to edit'), findsOneWidget);
      expect(handle, findsNothing);
      final pc = find.byKey(const ValueKey('canvas-node:pc'));
      await tester.drag(pc, const Offset(24, 12));
      await tester.pumpAndSettle();
      expect(repository.policy.nodePositions['pc'], isNotNull);
      expect(repository.policy.paths.single.toJson(), path.toJson());
      expect(backend.disconnectCount, 0);
      await tester.pageBack();
      await tester.pumpAndSettle();
      final row = find.widgetWithText(ListTile, path.name);
      await tester.scrollUntilVisible(
        row,
        180,
        scrollable: find
            .descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(tester.widget<ListTile>(row).onTap, isNull);
      final toggle = find.descendant(of: row, matching: find.byType(Switch));
      expect(tester.widget<Switch>(toggle).onChanged, isNull);
      final actions = find.descendant(
        of: row,
        matching: find.byType(PopupMenuButton<String>),
      );
      expect(tester.widget<PopupMenuButton<String>>(actions).enabled, isFalse);
      await controller.disconnect();
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(toggle).onChanged, isNotNull);
      expect(tester.widget<PopupMenuButton<String>>(actions).enabled, isTrue);
    },
  );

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
        matching: find.text('Routing'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.dragFrom(
      tester.getTopLeft(find.byType(ListView).last) + const Offset(5, 50),
      const Offset(0, -700),
    );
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
      conditions: [
        const Condition(ConditionKind.domain, 'example.com'),
        const Condition(ConditionKind.cidr, '192.0.2.0/24'),
      ],
      exit: ExitKind.block,
      priority: 10,
    );
    final diagnosticProfile = parseVlessUri(
      'vless://123e4567-e89b-12d3-a456-426614174000@vpn.example.com:443?security=reality&sni=front.example.com&pbk=public-key&sid=abcd&fp=chrome&type=tcp#Diagnostic%20VPS',
    );
    final repository = MemoryRepository()
      ..profiles = [diagnosticProfile]
      ..policy = RoutingPolicy(
        paths: [path],
        defaultExit: ExitKind.vless,
        defaultProfileId: diagnosticProfile.id,
      );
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
        matching: find.text('Routing'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -1000));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Domain'),
      'example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Resolved IP (optional)'),
      '192.0.2.1',
    );
    await tester.drag(find.byType(ListView).last, const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inspect route'));
    await tester.pumpAndSettle();
    expect(find.text('Example route → block'), findsOneWidget);
    expect(
      find.text(
        'Conditions (OR): Exact domain: example.com OR CIDR range: 192.0.2.0/24',
      ),
      findsOneWidget,
    );
    expect(find.text('Processing: PC → block'), findsOneWidget);
    expect(
      find.textContaining('Policy preview; no traffic has been observed.'),
      findsOneWidget,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Resolved IP (optional)'),
      '192.0.2.999',
    );
    await tester.pumpAndSettle();
    expect(find.text('Example route → block'), findsNothing);
    await tester.tap(find.text('Inspect route'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid IPv4 or IPv6 address.'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextField, 'Domain'),
      'other.example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Resolved IP (optional)'),
      '198.51.100.1',
    );
    await tester.tap(find.text('Inspect route'));
    await tester.pumpAndSettle();
    expect(find.text('Other → vless'), findsOneWidget);
    expect(find.text('Proxy profile: Diagnostic VPS'), findsOneWidget);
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

  testWidgets('window exit waits for an already running disconnect', (
    tester,
  ) async {
    final stopping = Completer<void>();
    final backend = FakeBackend(stopping: stopping.future);
    final controller = AppController(
      repository: MemoryRepository(),
      backend: backend,
      zapretManager: MemoryZapretManager(),
      xrayInstaller: MemoryXrayInstaller(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Disconnect'));
    await tester.pump();
    expect(controller.status, ConnectionStatus.disconnecting);

    AppExitResponse? response;
    final exit = tester.binding.handleRequestAppExit().then(
      (value) => response = value,
    );
    await tester.pump();
    final beforeCleanup = response;
    stopping.complete();
    await tester.pumpAndSettle();

    expect(beforeCleanup, isNull, reason: 'Close must wait for disconnect.');
    expect(await exit, AppExitResponse.exit);
    expect(backend.disconnectCount, 1);
  });

  for (final fails in [false, true]) {
    testWidgets(
      'window exit cancels startup and ${fails ? 'keeps cleanup visible on failure' : 'waits for successful cleanup'}',
      (tester) async {
        final starting = Completer<void>();
        final stopping = Completer<void>();
        final backend = FakeBackend(
          starting: starting.future,
          stopping: stopping.future,
        )..failDisconnect = fails;
        final controller = AppController(
          repository: MemoryRepository(),
          backend: backend,
          zapretManager: MemoryZapretManager(),
          xrayInstaller: MemoryXrayInstaller(),
        );
        addTearDown(controller.dispose);
        await controller.initialize();
        await tester.pumpWidget(UniVpnApp(controller: controller));
        await tester.tap(find.text('Connect'));
        await tester.pump();
        expect(backend.connectCount, 1);

        AppExitResponse? response;
        final exit = tester.binding.handleRequestAppExit().then(
          (value) => response = value,
        );
        await tester.pump();
        final requestedCancellation = controller.cancellingConnect;
        starting.complete();
        await tester.pump();
        final responseBeforeCleanup = response;
        stopping.complete();
        await tester.pumpAndSettle();

        expect(requestedCancellation, isTrue);
        expect(responseBeforeCleanup, isNull);
        expect(backend.disconnectCount, 1);
        expect(
          await exit,
          fails ? AppExitResponse.cancel : AppExitResponse.exit,
        );
        expect(controller.cleanupRequired, fails);
        expect(
          find.text(fails ? 'Retry cleanup' : 'Disconnected'),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets('Settings installs only the pinned Zapret release', (
    tester,
  ) async {
    final zapret = MemoryZapretManager()
      ..latest = const ZapretRelease(
        version: '1.11.0',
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
    expect(controller.zapretInstalled, isNull);
    await tester.ensureVisible(find.text('Install verified release'));
    await tester.tap(find.text('Install verified release'));
    await tester.pumpAndSettle();
    expect(zapret.installed, pinnedZapretRelease.version);
    expect(find.text('Update Zapret'), findsNothing);
    expect(controller.zapretInstalled, pinnedZapretRelease.version);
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
        matching: find.text('Routing'),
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
    await tester.pumpAndSettle();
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
