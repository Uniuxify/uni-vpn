import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/ui/routing_canvas.dart';

void main() {
  testWidgets(
    'Canvas drags persist coordinates, reload positions and edit the selected path',
    (tester) async {
      final path = createPath(
        name: 'Example',
        conditions: [const Condition(ConditionKind.domain, 'example.com')],
        exit: ExitKind.block,
        priority: 0,
      );
      var policy = RoutingPolicy(paths: [path]);
      String? edited;
      Widget build() => MaterialApp(
        home: Scaffold(
          body: RoutingCanvas(
            key: ValueKey(policy),
            policy: policy,
            profiles: const [],
            onMove: (id, point) async {
              policy = policy.withNodePosition(id, point);
            },
            onEdit: (value) => edited = value.id,
          ),
        ),
      );
      await tester.pumpWidget(build());
      expect(find.text('Direct'), findsOneWidget);
      expect(find.text('Block'), findsOneWidget);
      final node = find.byKey(
        ValueKey('canvas-node:${analyzePath(path).selector.id}'),
      );
      final before = tester.getTopLeft(node);
      final gesture = await tester.startGesture(tester.getCenter(node));
      await gesture.moveBy(const Offset(25, 25));
      await tester.pump();
      await gesture.moveBy(const Offset(45, 35));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      final saved = policy.nodePositions[analyzePath(path).selector.id]!;
      expect(saved.x, greaterThan(230));
      expect(saved.y, greaterThan(30));
      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      final after = tester.getTopLeft(node);
      expect(after.dx - before.dx, closeTo(saved.x - 230, .01));
      expect(after.dy - before.dy, closeTo(saved.y - 30, .01));
      await tester.tap(node);
      await tester.pumpAndSettle();
      expect(edited, path.id);
    },
  );
}
