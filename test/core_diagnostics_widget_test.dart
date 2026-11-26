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
    'Settings shows live routes and can toggle the minute timestamp',
    (tester) async {
      final backend = _DiagnosticBackend();
      final controller = AppController(
        repository: MemoryRepository(),
        backend: backend,
        zapretManager: MemoryZapretManager(),
        xrayInstaller: MemoryXrayInstaller(),
      );
      addTearDown(backend.coreDiagnostics.dispose);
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
            '[zapret:1] so taking detour [direct] for [tcp:example.test:443]\n',
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Zapret → Direct'), findsOneWidget);
      expect(find.text('tcp:example.test:443'), findsOneWidget);
      final time = find.text('[2026-11-26 15:09]');
      expect(time, findsNothing);
      await tester.tap(find.text('Show time'));
      await tester.pumpAndSettle();
      expect(time, findsOneWidget);
      await tester.tap(find.text('Show time'));
      await tester.pumpAndSettle();
      expect(time, findsNothing);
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
