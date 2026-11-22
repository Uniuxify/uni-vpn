import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/app_controller.dart';
import 'package:uni_vpn_client/application/backend.dart';
import 'package:uni_vpn_client/application/repository.dart';
import 'package:uni_vpn_client/ui/app.dart';

class FakeBackend implements VpnBackend {
  @override
  Future<void> connect(
    Map<String, Object?> configuration, {
    required bool usesZapret,
  }) async {}
  @override
  Future<void> disconnect() async {}
}

void main() {
  testWidgets('main screen, graph editor, and saved path share one policy', (
    tester,
  ) async {
    final controller = AppController(
      repository: MemoryRepository(),
      backend: FakeBackend(),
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
