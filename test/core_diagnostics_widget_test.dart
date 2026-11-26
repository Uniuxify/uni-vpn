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
