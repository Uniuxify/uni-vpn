import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uni_vpn_client/application/app_controller.dart';
import 'package:uni_vpn_client/application/backend.dart';
import 'package:uni_vpn_client/application/core_diagnostics.dart';
import 'package:uni_vpn_client/application/repository.dart';
import 'package:uni_vpn_client/application/xray_installer.dart';
import 'package:uni_vpn_client/application/zapret_manager.dart';
import 'package:uni_vpn_client/domain/core_diagnostic.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/profile.dart';
import 'package:uni_vpn_client/ui/app.dart';

class _DiagnosticBackend implements VpnBackend, CoreDiagnosticSource {
  @override
  final coreDiagnostics = CoreDiagnostics();
  int disconnects = 0;
  @override
  Stream<String> get unexpectedExits => const Stream.empty();
  @override
  Future<void> prepare() async {}
  @override
  Future<void> connect(
    Map<String, Object?> configuration, {
    Future<void> Function()? beforeNetworking,
  }) async {
    await beforeNetworking?.call();
  }

  @override
  Future<void> disconnect() async {
    disconnects++;
  }
}

void main() {
  testWidgets(
    'Settings filters live destinations while preserving routes and timestamps',
    (tester) async {
      final backend = _DiagnosticBackend();
      const profileLink =
          'vless://123e4567-e89b-12d3-a456-426614174000@vpn.example.test:443'
          '?security=reality&sni=front.example.test&pbk=test-key&sid=abcd';
      final office = parseVlessUri('$profileLink#Office', id: 'office-fixture');
      final travel = parseVlessUri('$profileLink#Travel', id: 'travel-fixture');
      final repository = MemoryRepository()
        ..profiles = [office, travel]
        ..policy = RoutingPolicy(
          paths: [
            createPath(
              name: 'Travel site',
              conditions: [
                const Condition(ConditionKind.domain, 'travel.test'),
              ],
              exit: ExitKind.vless,
              profileId: travel.id,
              priority: 1,
            ),
          ],
        ).withDefaultExit(ExitKind.vless, profileId: office.id);
      final controller = AppController(
        repository: repository,
        backend: backend,
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
      addTearDown(backend.coreDiagnostics.dispose);
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.connect();
      expect(controller.status, ConnectionStatus.connected);
      await tester.pumpWidget(UniVpnApp(controller: controller));
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Settings'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('View live logs'),
        250,
        scrollable: find
            .descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('View live logs'));
      await tester.pumpAndSettle();
      expect(find.text('Waiting for Xray traffic…'), findsOneWidget);
      await backend.coreDiagnostics.consume(
        Stream.value(
          utf8.encode(
            '2026/11/26 15:09:50.709426 [Info] [911] app/dispatcher: Hit route rule: '
            '[zapret:1] so taking detour [direct] for [tcp:example.test:443]\n'
            '2026/11/26 15:09:50.709426 [Info] app/dispatcher: Hit route rule: '
            '[route:1:fixture] so taking detour [vless:travel-fixture] for [tcp:travel.test:443]\n'
            '2026/11/26 15:09:50.709426 [Info] app/dispatcher: Hit route rule: '
            '[default] so taking detour [vless:office-fixture] for [tcp:office.test:443]\n',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Zapret → Direct'), findsOneWidget);
      expect(find.text('tcp:example.test:443'), findsOneWidget);
      expect(find.text('Proxy profile Travel'), findsOneWidget);
      expect(find.text('Proxy profile Office'), findsOneWidget);
      expect(find.textContaining('travel-fixture'), findsNothing);
      final time = find.text('[2026-11-26 15:09]');
      expect(time, findsNothing);
      await tester.tap(find.text('Show time'));
      await tester.pumpAndSettle();
      expect(time, findsNWidgets(3));
      await tester.tap(find.text('Show time'));
      await tester.pumpAndSettle();
      expect(time, findsNothing);

      final filter = find.widgetWithText(TextField, 'Filter destinations');
      await tester.enterText(filter, ' EXAMPLE.TEST ');
      await tester.pumpAndSettle();
      expect(find.text('tcp:example.test:443'), findsOneWidget);
      expect(find.text('tcp:travel.test:443'), findsNothing);
      await tester.enterText(filter, 'udp:');
      await tester.pumpAndSettle();
      expect(find.text('No matching connections.'), findsOneWidget);
      await backend.coreDiagnostics.consume(
        Stream.value(
          utf8.encode(
            '2026/11/26 15:09:51.000001 [Info] app/dispatcher: Hit route rule: '
            '[default] so taking detour [direct] for [udp:192.0.2.1:50000]\n',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('udp:192.0.2.1:50000'), findsOneWidget);
      expect(find.text('No matching connections.'), findsNothing);
      expect(find.text('tcp:example.test:443'), findsNothing);
      await tester.tap(find.text('Capture matching traffic only'));
      await tester.pumpAndSettle();
      const background =
          '2026/11/26 15:09:51.000002 [Info] app/dispatcher: Hit route rule: '
          '[default] so taking detour [direct] for [tcp:background.test:443]\n';
      await backend.coreDiagnostics.consume(
        Stream.value(utf8.encode(List.filled(501, background).join())),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('udp:192.0.2.1:50000'), findsOneWidget);
      await tester.enterText(filter, '');
      await tester.pumpAndSettle();
      expect(find.text('tcp:example.test:443'), findsOneWidget);
      expect(find.text('tcp:background.test:443'), findsNothing);
      await backend.coreDiagnostics.consume(
        Stream.value(utf8.encode(background)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('tcp:background.test:443'), findsOneWidget);

      Future<void> selectRoute(String route) async {
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(route).last);
        await tester.pumpAndSettle();
      }

      await selectRoute('Proxy');
      expect(find.text('Proxy profile Travel'), findsOneWidget);
      expect(find.text('tcp:background.test:443'), findsNothing);
      expect(find.text('tcp:example.test:443'), findsNothing);
      await tester.tap(find.text('Capture matching traffic only'));
      await backend.coreDiagnostics.consume(
        Stream.value(
          utf8.encode(
            background.replaceFirst('background.test', 'excluded.test'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await selectRoute('Direct');
      expect(find.text('udp:192.0.2.1:50000'), findsOneWidget);
      expect(find.text('tcp:example.test:443'), findsNothing);
      expect(find.text('Proxy profile Travel'), findsNothing);
      await selectRoute('Zapret → Direct');
      expect(find.text('tcp:example.test:443'), findsOneWidget);
      expect(find.text('udp:192.0.2.1:50000'), findsNothing);
      await selectRoute('All routes');
      expect(find.text('tcp:excluded.test:443'), findsNothing);
      await tester.tap(find.text('Clear logs'));
      await tester.pumpAndSettle();
      expect(find.text('Zapret → Direct'), findsNothing);
      expect(find.text('Waiting for Xray traffic…'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(backend.coreDiagnostics.trafficLog.entries, isEmpty);
      expect(backend.disconnects, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Settings shows live safe core events and clears without disconnecting',
    (tester) async {
      final backend = _DiagnosticBackend();
      final controller = AppController(
        repository: MemoryRepository(),
        backend: backend,
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
      addTearDown(backend.coreDiagnostics.dispose);
      await controller.initialize();
      await tester.pumpWidget(UniVpnApp(controller: controller));
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Settings'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).last, const Offset(0, -1800));
      await tester.pumpAndSettle();
      expect(find.text('No classified Xray errors recorded.'), findsOneWidget);
      await backend.coreDiagnostics.consume(
        Stream.value(
          utf8.encode(
            'i/o timeout vless://secret-uuid@private.example\n'
            'i/o timeout subscription=https://secret.example/token\n',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.textContaining('A network connection timed out. (2)'),
        findsOneWidget,
      );
      expect(find.textContaining('secret-uuid'), findsNothing);
      expect(find.textContaining('secret.example'), findsNothing);
      expect(controller.status, ConnectionStatus.disconnected);
      await tester.ensureVisible(find.text('Clear connection events'));
      await tester.tap(find.text('Clear connection events'));
      await tester.pump();
      expect(find.text('No classified Xray errors recorded.'), findsOneWidget);
      expect(controller.coreDiagnostics, isEmpty);
      expect(backend.disconnects, 0);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      backend.coreDiagnostics.add(CoreIssue.dnsFailure);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    },
  );
}
