import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show LogicalKeyboardKey, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uni_vpn_client/application/app_controller.dart';
import 'package:uni_vpn_client/application/backend.dart';
import 'package:uni_vpn_client/application/core_diagnostics.dart';
import 'package:uni_vpn_client/application/credential_store_io.dart';
import 'package:uni_vpn_client/application/geodata_loader_io.dart';
import 'package:uni_vpn_client/application/process_shutdown_io.dart';
import 'package:uni_vpn_client/application/repository.dart';
import 'package:uni_vpn_client/application/repository_io.dart';
import 'package:uni_vpn_client/application/windows_privileges.dart';
import 'package:uni_vpn_client/application/xray_executable_io.dart';
import 'package:uni_vpn_client/application/xray_installer.dart';
import 'package:uni_vpn_client/application/xray_installer_io.dart';
import 'package:uni_vpn_client/application/zapret_manager.dart';
import 'package:uni_vpn_client/application/zapret_manager_io.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/zapret_release.dart';
import 'package:uni_vpn_client/domain/profile.dart';
import 'package:uni_vpn_client/domain/standard_routing.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';
import 'package:uni_vpn_client/ui/app.dart';

class _OfflineBackend implements VpnBackend {
  @override
  Stream<String> get unexpectedExits => const Stream.empty();
  @override
  Future<void> prepare() async {}
  @override
  Future<void> connect(
    Map<String, Object?> configuration, {
    Future<void> Function()? beforeNetworking,
  }) async => throw StateError('Offline smoke test does not start networking.');
  @override
  Future<void> disconnect() async {}
}

class _LogSmokeBackend extends _OfflineBackend implements CoreDiagnosticSource {
  @override
  final coreDiagnostics = CoreDiagnostics();
}

class _PolicySmokeRepository extends WindowsRepository {
  _PolicySmokeRepository(Directory root)
    : super(supportDirectory: () async => root);

  // This journey exercises filesystem policy storage only.
  @override
  Future<List<VlessProfile>> loadProfiles() async => [];

  @override
  Future<String?> loadSubscriptionUrl() async => null;
}

class _ControlledBackend extends _OfflineBackend
    implements CancellableVpnBackend {
  final starting = Completer<void>();
  final stopping = Completer<void>();
  int starts = 0;
  int stops = 0;
  int cancellations = 0;

  @override
  void cancelStartup() {
    cancellations++;
  }

  @override
  Future<void> connect(
    Map<String, Object?> configuration, {
    Future<void> Function()? beforeNetworking,
  }) async {
    if (beforeNetworking != null) await beforeNetworking();
    starts++;
    return starting.future;
  }

  @override
  Future<void> disconnect() {
    stops++;
    return stopping.future;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Windows runner reports the application release version', (
    tester,
  ) async {
    final manifest = await File('pubspec.yaml').readAsString();
    final version = RegExp(
      r'^version: (\S+)',
      multiLine: true,
    ).firstMatch(manifest)![1];
    expect(
      await const MethodChannel('uni_vpn/app_info')
          .invokeMethod<String>('version'),
      version,
    );
  });

  testWidgets(
    'Native Settings renders live decisions from the verified Xray core',
    (tester) async {
      final executable = await WindowsXrayInstaller(
        supportDirectory: () async => Directory('runtime').absolute,
      ).verifiedExecutable();
      expect(
        executable,
        isNotNull,
        reason: 'The local fixture must be verified.',
      );
      final root = await Directory.systemTemp.createTemp('uni-vpn-log-smoke-');
      addTearDown(() => root.delete(recursive: true));
      final local = InternetAddress.loopbackIPv4;
      final target = await HttpServer.bind(local, 0);
      addTearDown(() => target.close(force: true));
      var deliveries = 0;
      target.listen((request) async {
        deliveries++;
        request.response.statusCode = HttpStatus.noContent;
        await request.response.close();
      });
      final reservation = await ServerSocket.bind(local, 0);
      final proxyPort = reservation.port;
      await reservation.close();
      const directHost = 'log-allowed.example.test';
      const blockedHost = 'log-blocked.example.test';
      final configuration = compileXrayConfig(
        RoutingPolicy(
          defaultExit: ExitKind.block,
          paths: [
            createPath(
              name: 'Zapret log control',
              conditions: [const Condition(ConditionKind.domain, directHost)],
              exit: ExitKind.direct,
              zapret: true,
              priority: 0,
            ),
          ],
        ),
        [],
      );
      configuration['inbounds'] = [
        {
          'tag': 'test-http',
          'listen': local.address,
          'port': proxyPort,
          'protocol': 'http',
        },
      ];
      (configuration['outbounds'] as List<Map<String, Object?>>)
          .first['settings'] = {
        'redirect': '${local.address}:${target.port}',
      };
      final config = await File('${root.path}/config.json')
          .writeAsString(jsonEncode(configuration));
      final backend = _LogSmokeBackend();
      addTearDown(backend.coreDiagnostics.dispose);
      final controller = AppController(
        repository: MemoryRepository(),
        backend: backend,
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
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
      final button = find.text('View live logs');
      await tester.scrollUntilVisible(
        button,
        250,
        scrollable: find
            .descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await Scrollable.ensureVisible(tester.element(button), alignment: 0.4);
      await tester.pumpAndSettle();
      await tester.tap(button.hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Connection is off. Nothing to log.'), findsOneWidget);
      final process = await Process.start(
        executable!.path,
        ['run', '-c', config.path],
        environment: {'XRAY_LOCATION_ASSET': executable.parent.path},
      );
      final streams = Future.wait([
        backend.coreDiagnostics.consume(process.stdout),
        backend.coreDiagnostics.consume(process.stderr),
      ]);
      try {
        Future<ProcessResult> request(String host) => Process.run('curl.exe', [
          '--disable',
          '--silent',
          '--fail',
          '--noproxy',
          '',
          '--proxy',
          'http://${local.address}:$proxyPort',
          if (host == directHost) ...['--retry', '2', '--retry-connrefused'],
          '--max-time',
          '3',
          '--output',
          'NUL',
          '--write-out',
          '%{http_code}',
          'http://$host:${target.port}/probe',
        ]);
        final allowed = await request(directHost);
        expect(allowed.exitCode, 0);
        expect(allowed.stdout, '204');
        final blocked = await request(blockedHost);
        expect(blocked.stdout, isNot('204'));
        expect(deliveries, 1);
        final route = find.text('Zapret → Direct');
        final deadline = DateTime.now().add(const Duration(seconds: 4));
        while ((route.evaluate().isEmpty ||
                find.text('Block').evaluate().isEmpty) &&
            DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(route, findsOneWidget);
        expect(find.text('Block'), findsOneWidget);
        expect(find.text('tcp:$directHost:${target.port}'), findsOneWidget);
        expect(find.text('tcp:$blockedHost:${target.port}'), findsOneWidget);
        await tester.tap(find.text('Clear logs'));
        await tester.pumpAndSettle();
        expect(find.text('Connection is off. Nothing to log.'), findsOneWidget);
      } finally {
        try {
          await stopOwnedProcess(process, 'Xray log smoke');
          await streams;
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
        }
      }
    },
    skip:
        !Platform.isWindows ||
        !File('runtime/xray/$xrayVersion/xray.exe').existsSync(),
  );

  testWidgets(
    'Fresh Windows offers three built-in profiles and resets edits on confirmation',
    (tester) async {
      final root = await Directory.systemTemp.createTemp(
        'uni-vpn-standard-smoke-',
      );
      addTearDown(() => root.delete(recursive: true));
      final repository = _PolicySmokeRepository(root);
      final zapret = MemoryZapretManager();
      final controller = AppController(
        repository: repository,
        backend: _OfflineBackend(),
        zapretManager: zapret,
        xrayInstaller: MemoryXrayInstaller(),
        includeBuiltInRouting: true,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(
        (await repository.loadRoutingProfiles())?.activeId,
        standardRoutingId,
      );
      await controller.moveCanvasNode('pc', const NodePosition(25, 45));
      await tester.pumpWidget(UniVpnApp(controller: controller));
      await tester.tap(find.byKey(const Key('connectionButton')));
      await tester.pumpAndSettle();
      expect(
        find.text('Choose a proxy profile for Other in Routing.'),
        findsOneWidget,
      );
      expect(find.text('Connect'), findsOneWidget);
      expect(find.text('Retry cleanup'), findsNothing);
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Routing'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Smart Routing'), findsOneWidget);
      final picker = find.byType(DropdownButton<String>);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      expect(find.text('Zapret Only'), findsOneWidget);
      await tester.tap(find.text('All Proxy'));
      await tester.pumpAndSettle();
      expect(controller.activeRoutingProfileId, allProxyRoutingId);
      await controller.savePolicy(const RoutingPolicy(defaultExit: ExitKind.block));
      await controller.moveCanvasNode('pc', const NodePosition(45, 60));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Reset profile'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(controller.policy.defaultExit, ExitKind.block);
      await tester.tap(find.byTooltip('Reset profile'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Reset profile'));
      await tester.pumpAndSettle();
      final restored = (await repository.loadRoutingProfiles())!;
      expect(restored.activeId, allProxyRoutingId);
      expect(
        restored.active.policy.toJson(),
        builtInRoutingPolicy(allProxyRoutingId).toJson(),
      );
      expect(
        restored.select(standardRoutingId).active.policy.nodePositions['pc']?.x,
        25,
      );
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Smart Routing'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Expand graph'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Fit graph'));
      await tester.pumpAndSettle();
      expect(find.text('Proxy profile required'), findsOneWidget);
      expect(find.text('Zapret'), findsNothing);
      zapret
        ..installed = '1.10.4'
        ..availableStrategies = ['general.bat'];
      await controller.initialize();
      await tester.pumpAndSettle();
      expect(find.text('Zapret'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Routing profiles keep separate graphs and survive a fresh controller',
    (tester) async {
      final root = await Directory.systemTemp.createTemp(
        'uni-vpn-routing-profiles-',
      );
      addTearDown(() => root.delete(recursive: true));
      final repository = _PolicySmokeRepository(root);
      final original = RoutingPolicy(
        paths: [
          createPath(
            name: 'Legacy destination',
            conditions: const [Condition(ConditionKind.domain, 'example.com')],
            exit: ExitKind.block,
            priority: 10,
          ),
        ],
      ).withNodePosition('pc', const NodePosition(31, 42));
      await repository.savePolicy(original);
      AppController createController() => AppController(
        repository: _PolicySmokeRepository(root),
        backend: _OfflineBackend(),
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
      final controller = createController();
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
      await tester.tap(find.byTooltip('Add routing profile'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Routing profile name'),
        'Secondary',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(find.text('Secondary'), findsOneWidget);
      expect(controller.policy.paths, isEmpty);
      await controller.moveCanvasNode('pc', const NodePosition(9, 11));
      await controller.reconnectCanvasPath(
        otherRoutingNodeId,
        ExitKind.block,
        null,
      );
      await tester.pumpAndSettle();

      final picker = find.byType(DropdownButton<String>);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Current routing').last);
      await tester.pumpAndSettle();
      expect(controller.policy.toJson(), original.toJson());
      expect(find.text('Legacy destination'), findsWidgets);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Secondary').last);
      await tester.pumpAndSettle();
      expect(controller.policy.defaultExit, ExitKind.block);
      expect(controller.policy.nodePositions['pc']?.x, 9);
      expect(controller.policy.paths, isEmpty);

      final restarted = createController();
      addTearDown(restarted.dispose);
      await restarted.initialize();
      expect(
        restarted.activeRoutingProfileId,
        controller.activeRoutingProfileId,
      );
      expect(restarted.policy.toJson(), controller.policy.toJson());
      expect((await repository.loadPolicy()).toJson(), original.toJson());
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Windows Settings installs and launches the pinned Xray release',
    (tester) async {
      final support = await Directory.systemTemp.createTemp(
        'uni-vpn-xray-install-smoke-',
      );
      final installer = WindowsXrayInstaller(
        supportDirectory: () async => support,
      );
      final controller = AppController(
        repository: MemoryRepository(),
        backend: _OfflineBackend(),
        zapretManager: MemoryZapretManager(),
        xrayInstaller: installer,
        geoDataLoader: WindowsGeoDataLoader(
          environment: const {},
          selectCore: () => selectXrayCore(
            supportDirectory: () async => support,
            environment: const {},
          ),
        ),
      );
      try {
        final release = await Directory('${support.path}/xray/$xrayVersion')
            .create(recursive: true);
        await File('${release.path}/xray.exe')
            .writeAsString('damaged install');
        for (final name in ['wintun.dll', 'geoip.dat', 'geosite.dat']) {
          await File('${release.path}/$name').create();
        }
        await File('${release.path}/.verified-release').writeAsString(
          '$xrayVersion $xrayArchiveSha256',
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
        final settingsList = find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first;
        final install = find.text('Install verified Xray core');
        await tester.scrollUntilVisible(install, 220, scrollable: settingsList);
        await Scrollable.ensureVisible(tester.element(install), alignment: 0.4);
        await tester.pumpAndSettle();
        await tester.tap(install.hitTestable());
        await tester.pump();
        expect(controller.xrayBusy, isTrue);
        final timeout = DateTime.now().add(
          const Duration(minutes: 3, seconds: 20),
        );
        while (controller.xrayBusy && DateTime.now().isBefore(timeout)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(controller.xrayBusy, isFalse);
        await tester.pump();
        final downloadFailed = find
            .textContaining('download or checksum validation failed')
            .evaluate()
            .isNotEmpty;
        expect(
          controller.xrayInstalled,
          isTrue,
          reason: downloadFailed
              ? 'The installer reported a download or checksum failure.'
              : 'The installer must report a verified installed release.',
        );
        expect(
          find.text('Xray core $xrayVersion'),
          findsOneWidget,
          reason:
              'Settings must confirm the pinned release after verification.',
        );
        expect(install, findsNothing);
        final marker = File('${release.path}/.verified-release');
        expect(
          (await marker.readAsString()).trim(),
          '$xrayVersion $xrayArchiveSha256',
        );
        final report = await Process.run('${release.path}/xray.exe', [
          'version',
        ]);
        expect(report.exitCode, 0);
        expect(report.stdout, startsWith('Xray ${xrayVersion.substring(1)} '));
        final backup = await release.parent
            .list()
            .where((entry) => entry.path.endsWith('.incomplete'))
            .single;
        expect(
          await File('${backup.path}/xray.exe').readAsString(),
          'damaged install',
        );
        expect(
          await File('${support.path}/install-xray.ps1').exists(),
          isFalse,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.subscriptionClient.close();
        controller.dispose();
        await support.delete(recursive: true);
      }
    },
    skip:
        !Platform.isWindows ||
        Platform.environment['UNI_VPN_LIVE_XRAY_INSTALL_TEST'] != '1',
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets(
    'Windows Settings installs the pinned verified Zapret release',
    (tester) async {
      final support = await Directory.systemTemp.createTemp(
        'uni-vpn-zapret-install-smoke-',
      );
      final legacyVersion = File('${support.path}/zapret-version.txt');
      final client = http.Client();
      final controller = AppController(
        repository: _PolicySmokeRepository(support),
        backend: _OfflineBackend(),
        zapretManager: WindowsZapretManager(
          client: client,
          supportDirectory: () async => support,
        ),
        xrayInstaller: MemoryXrayInstaller(),
      );
      try {
        await legacyVersion.writeAsString('1.10.3');
        const release = pinnedZapretRelease;
        final installed = Directory(
          '${support.path}/zapret/${release.version}',
        );
        final package =
            '${installed.path}/zapret-discord-youtube-${release.version}';
        for (final path in [
          'bin/winws.exe',
          'bin/WinDivert.dll',
          'bin/WinDivert64.sys',
          'bin/cygwin1.dll',
          'lists/list-google.txt',
          'general.bat',
        ]) {
          final damaged = File('$package/$path');
          await damaged.parent.create(recursive: true);
          await damaged.writeAsString('damaged install');
        }
        final marker = File('${installed.path}/.verified-release');
        await marker.writeAsString('${release.version} ${release.sha256}');
        await controller.initialize();
        await tester.pumpWidget(UniVpnApp(controller: controller));
        await tester.tap(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text('Settings'),
          ),
        );
        await tester.pumpAndSettle();
        final settingsList = find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first;
        expect(controller.zapretInstalled, isNull);
        final install = find.text('Install verified release');
        await tester.scrollUntilVisible(install, 220, scrollable: settingsList);
        await Scrollable.ensureVisible(tester.element(install), alignment: 0.4);
        await tester.pumpAndSettle();
        await tester.tap(install.hitTestable());
        await tester.pump();
        final installDeadline = DateTime.now().add(
          const Duration(minutes: 3, seconds: 20),
        );
        while (controller.zapretBusy &&
            DateTime.now().isBefore(installDeadline)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(controller.zapretBusy, isFalse);
        await tester.pump();

        expect(controller.zapretStrategies, isNotEmpty);
        expect(find.text('Zapret v${release.version}'), findsOneWidget);
        expect(
          (await marker.readAsString()).trim(),
          '${release.version} ${release.sha256}',
        );
        final backup = await installed.parent
            .list()
            .where((entry) => entry.path.endsWith('.incomplete'))
            .single;
        expect(
          await File(
            '${backup.path}/zapret-discord-youtube-${release.version}/bin/winws.exe',
          ).readAsString(),
          'damaged install',
        );
        expect(
          await File('${support.path}/install-zapret.ps1').exists(),
          isFalse,
        );
        expect(await legacyVersion.readAsString(), '1.10.3');
        debugPrint(
          'Verified Zapret ${release.version} installed from Settings.',
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.subscriptionClient.close();
        controller.dispose();
        client.close();
        await support.delete(recursive: true);
      }
    },
    skip:
        !Platform.isWindows ||
        Platform.environment['UNI_VPN_LIVE_ZAPRET_INSTALL_TEST'] != '1',
    timeout: const Timeout(Duration(minutes: 5)),
  );

  testWidgets('Native power control waits for connection and cleanup', (
    tester,
  ) async {
    final backend = _ControlledBackend();
    final zapret = MemoryZapretManager()
      ..installed = '1.10.4'
      ..availableStrategies = ['general.bat'];
    final repository = MemoryRepository()
      ..policy = RoutingPolicy(
        paths: [
          createPath(
            name: 'Test processor',
            conditions: const [
              Condition(ConditionKind.domainSuffix, 'example.com'),
            ],
            exit: ExitKind.direct,
            zapret: true,
            priority: 10,
          ),
        ],
      );
    final controller = AppController(
      repository: repository,
      backend: backend,
      zapretManager: zapret,
      xrayInstaller: MemoryXrayInstaller(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    expect(find.text('Disconnected'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('Connecting'), findsOneWidget);
    expect(find.text('Connected'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(zapret.startCount, 1);
    await controller.connect();
    await tester.pump();
    expect(backend.starts, 1);

    backend.starting.complete();
    await tester.pumpAndSettle();
    expect(find.text('Connected'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.tap(find.text('Disconnect'));
    await tester.pump();
    expect(find.text('Disconnecting'), findsOneWidget);
    expect(find.text('Disconnected'), findsNothing);
    expect(backend.stops, 1);
    expect(zapret.stopCount, 0);

    backend.stopping.complete();
    await tester.pumpAndSettle();
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);
    expect(zapret.stopCount, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Native power button cancels an in-flight connection', (
    tester,
  ) async {
    final backend = _ControlledBackend();
    final zapret = MemoryZapretManager()
      ..installed = '1.10.4'
      ..availableStrategies = ['general.bat'];
    final repository = MemoryRepository()
      ..policy = RoutingPolicy(
        paths: [
          createPath(
            name: 'Cancel after starting Zapret',
            conditions: const [
              Condition(ConditionKind.domainSuffix, 'example.com'),
            ],
            exit: ExitKind.direct,
            zapret: true,
            priority: 10,
          ),
        ],
      );
    final controller = AppController(
      repository: repository,
      backend: backend,
      zapretManager: zapret,
      xrayInstaller: MemoryXrayInstaller(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(UniVpnApp(controller: controller));
    final power = find.byKey(const Key('connectionButton'));
    await tester.tap(power);
    await tester.pump();
    expect(find.text('Cancel'), findsOneWidget);
    expect(backend.starts, 1);
    expect(zapret.startCount, 1);
    await tester.tap(power);
    await tester.pump();
    expect(find.text('Cancelling connection'), findsOneWidget);
    expect(backend.cancellations, 1);

    backend.starting.complete();
    await tester.pump();
    expect(find.text('Connected'), findsNothing);
    expect(find.text('Cancelling connection'), findsOneWidget);
    expect(backend.stops, 1);
    expect(zapret.stopCount, 0);
    backend.stopping.complete();
    await tester.pumpAndSettle();
    expect(find.text('Disconnected'), findsOneWidget);
    expect(zapret.stopCount, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Windows privilege check agrees with the inherited administrator token',
    (tester) async {
      final reference = await Process.run('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-Command',
        r'[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)',
      ]);
      expect(reference.exitCode, 0);
      final elevated = reference.stdout.toString().trim().toLowerCase();
      expect(elevated, anyOf('true', 'false'));
      if (elevated == 'true') {
        await verifyWindowsNetworkPrivileges();
      } else {
        await expectLater(
          verifyWindowsNetworkPrivileges(),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              contains('Run as administrator'),
            ),
          ),
        );
      }
    },
  );

  testWidgets('Windows secure storage commits isolated credential snapshots', (
    tester,
  ) async {
    const storage = FlutterSecureStorage();
    final prefix = 'uni-vpn-smoke-${DateTime.now().microsecondsSinceEpoch}-';
    final root = await Directory.systemTemp.createTemp(
      'uni-vpn-native-credentials-',
    );
    final keys = <String>{};
    CredentialStore store() => CredentialStore(
      pointer: File('${root.path}/pointer.json'),
      readSecret: (key) => storage.read(key: '$prefix$key'),
      writeSecret: (key, value) async {
        keys.add('$prefix$key');
        await storage.write(key: '$prefix$key', value: value);
      },
    );
    try {
      VlessProfile fixture(int index) => parseVlessUri(
        'vless://123e4567-e89b-12d3-a456-426614174000@vpn.example.com:443?security=reality&sni=front.example.com&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=abcd&type=tcp#Native%20fixture',
        id: 'native-fixture-$index',
      );
      final old = CredentialState([
        fixture(0),
      ], 'https://example.com/old-test-fixture');
      final next = CredentialState([
        for (var index = 0; index < 20; index++) fixture(index),
      ], 'https://example.com/new-test-fixture');
      await store().save(old);
      expect((await store().load()).toJson(), old.toJson());
      await store().save(next);
      expect((await store().load()).toJson(), next.toJson());
      expect(keys.length, 2);
    } finally {
      for (final key in keys) {
        await storage.delete(key: key);
      }
      await root.delete(recursive: true);
    }
  });

  testWidgets(
    'Native graph saves node position and reconnects a path across reload',
    (tester) async {
      final root = await Directory.systemTemp.createTemp(
        'uni-vpn-native-policy-',
      );
      addTearDown(() => root.delete(recursive: true));
      AppController createController() => AppController(
        repository: _PolicySmokeRepository(root),
        backend: _OfflineBackend(),
        xrayInstaller: MemoryXrayInstaller(),
        zapretManager: MemoryZapretManager(),
      );
      final controller = createController();
      await controller.initialize();

      Future<void> settlePolicySave() async {
        // Flutter can stop scheduling frames before the policy rename finishes.
        final complete = Completer<void>();
        void observe() {
          if (!controller.busy && !complete.isCompleted) complete.complete();
        }

        controller.addListener(observe);
        try {
          observe();
          await complete.future.timeout(const Duration(seconds: 5));
        } finally {
          controller.removeListener(observe);
        }
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(UniVpnApp(controller: controller));
      expect(find.text('Disconnected'), findsOneWidget);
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
        'Smoke destination',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Value'),
        'example.com',
      );
      await tester.tap(find.text('Add condition'));
      await tester.pumpAndSettle();
      final extraCondition = find.widgetWithText(TextField, 'Value').last;
      await tester.ensureVisible(extraCondition);
      await tester.enterText(extraCondition, '192.0.2.1');
      await tester.pumpAndSettle();
      final save = find.text('Save path');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await settlePolicySave();
      final saved = await _PolicySmokeRepository(root).loadPolicy();
      expect(saved.paths.single.name, 'Smoke destination');
      expect(find.text('Smoke destination'), findsWidgets);
      expect(
        analyzePath(saved.paths.single).selector.conditions
            .map((value) => value.value),
        ['example.com', '192.0.2.1'],
      );
      await tester.tap(find.byTooltip('Expand graph'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Fit graph'));
      await tester.pumpAndSettle();
      expect(find.text('Direct'), findsOneWidget);
      expect(find.text('Block'), findsOneWidget);

      final selector = analyzePath(saved.paths.single).selector.id;
      final node = find.byKey(ValueKey('canvas-node:$selector'));
      final editButton = tester.element(
        find.descendant(of: node, matching: find.byType(OutlinedButton)),
      );
      bool editButtonFocused() {
        var found = false;
        FocusManager.instance.primaryFocus?.context?.visitAncestorElements((
          parent,
        ) {
          found = identical(parent, editButton);
          return !found;
        });
        return found;
      }

      for (var attempt = 0; attempt < 25 && !editButtonFocused(); attempt++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(editButtonFocused(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Edit path'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Edit path'), findsNothing);
      await tester.drag(node, const Offset(35, 26));
      await settlePolicySave();
      final moved = await _PolicySmokeRepository(root).loadPolicy();
      expect(moved.nodePositions[selector], isNotNull);
      expect(compileXrayConfig(moved, []), compileXrayConfig(saved, []));

      await tester.tap(find.byTooltip('Reconnect Smoke destination'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Connect to Block'));
      await settlePolicySave();
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();

      final reloaded = createController();
      await reloaded.initialize();
      final reloadedPath = analyzePath(reloaded.policy.paths.single);
      expect(
        reloadedPath.selector.conditions.map((condition) => condition.kind),
        [ConditionKind.domain, ConditionKind.ip],
      );
      expect(reloadedPath.exit.exit, ExitKind.block);
      expect(
        reloaded.policy.nodePositions[selector]?.toJson(),
        moved.nodePositions[selector]?.toJson(),
      );
      expect(
        compileXrayConfig(reloaded.policy, []),
        isNot(compileXrayConfig(moved, [])),
      );
      await tester.pumpWidget(UniVpnApp(controller: reloaded));
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Routing'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Smoke destination'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
      reloaded.dispose();
    },
  );

  testWidgets('Canvas editor saves path order, enablement, and deletion', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp(
      'uni-vpn-native-actions-',
    );
    addTearDown(() => root.delete(recursive: true));
    final repository = _PolicySmokeRepository(root);
    final first = createPath(
      name: 'First path',
      conditions: const [Condition(ConditionKind.domain, 'example.com')],
      exit: ExitKind.block,
      priority: 10,
    );
    final second = createPath(
      name: 'Second path',
      conditions: const [Condition(ConditionKind.domain, 'example.com')],
      exit: ExitKind.direct,
      priority: 20,
    );
    await repository.savePolicy(RoutingPolicy(paths: [first, second]));

    Future<void> openGraph() async {
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Routing'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Expand graph'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Fit graph'));
      await tester.pumpAndSettle();
    }

    Future<void> openPath(RoutePath path) async {
      final selectorId = analyzePath(path).selector.id;
      await tester.tap(find.byKey(ValueKey('canvas-node:$selectorId')));
      await tester.pumpAndSettle();
      expect(find.text('Edit path'), findsOneWidget);
    }

    Future<AppController> openApp() async {
      final controller = AppController(
        repository: _PolicySmokeRepository(root),
        backend: _OfflineBackend(),
        xrayInstaller: MemoryXrayInstaller(),
        zapretManager: MemoryZapretManager(),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await tester.pumpWidget(UniVpnApp(controller: controller));
      await openGraph();
      return controller;
    }

    await openApp();
    await openPath(first);
    final enabled = find.widgetWithText(SwitchListTile, 'Path enabled');
    await tester.ensureVisible(enabled);
    await tester.tap(enabled);
    await tester.pumpAndSettle();
    final order = find.byKey(const Key('pathOrder'));
    await tester.ensureVisible(order);
    await tester.tap(order);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move down').last);
    await tester.pumpAndSettle();
    final save = find.text('Save path');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());

    final reloaded = await openApp();
    final paths = reloaded.policy.paths.toList()
      ..sort((a, b) => a.priority.compareTo(b.priority));
    expect(paths.map((path) => path.id), [second.id, first.id]);
    expect(paths.map((path) => path.enabled), [true, false]);
    await openPath(second);
    final delete = find.widgetWithText(TextButton, 'Delete path');
    await tester.ensureVisible(delete);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(find.text('Delete path?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Edit path'), findsNothing);
    final remaining = (await _PolicySmokeRepository(
      root,
    ).loadPolicy()).paths.single;
    expect(remaining.id, first.id);
    expect(remaining.enabled, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
