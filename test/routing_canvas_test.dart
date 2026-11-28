import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/ui/routing_canvas.dart';

void main() {
  testWidgets('Tab brings an off-screen graph node into view for editing', (
    tester,
  ) async {
    final path = createPath(
      name: 'Example',
      conditions: const [Condition(ConditionKind.domain, 'example.com')],
      exit: ExitKind.direct,
      priority: 0,
    );
    final selector = analyzePath(path).selector.id;
    RoutePath? edited;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: RoutingCanvas(
              policy: RoutingPolicy(paths: [path]).withNodePosition(
                selector,
                const NodePosition(720, 220),
              ),
              profiles: const [],
              onMove: (_, _) async {},
              onEdit: (value) => edited = value,
              onReconnect: (_, _, _) async {},
            ),
          ),
        ),
      ),
    );
    final viewport = find.byType(InteractiveViewer);
    final node = find.byKey(ValueKey('canvas-node:$selector'));
    expect(tester.getRect(viewport).overlaps(tester.getRect(node)), isFalse);

    final buttonFocus = Focus.of(tester.element(find.text(path.name)));
    for (var step = 0; step < 12 && !buttonFocus.hasFocus; step++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    expect(buttonFocus.hasFocus, isTrue);
    expect(node.hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(edited?.id, path.id);
  });

  for (final zapret in [false, true]) {
    testWidgets(
      'Dragging an exit connection ${zapret ? 'rejects an incompatible Zapret route' : 'changes the visible saved route'}',
      (tester) async {
        final path = createPath(
          name: 'Example',
          conditions: [
            const Condition(ConditionKind.domainSuffix, 'example.com'),
          ],
          exit: ExitKind.direct,
          priority: 0,
          zapret: zapret,
        );
        var policy = RoutingPolicy(paths: [path]);
        var attempts = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, update) => RoutingCanvas(
                  policy: policy,
                  profiles: const [],
                  onMove: (_, _) async {},
                  onEdit: (_) {},
                  onReconnect: (id, exit, profile) async {
                    attempts++;
                    final next = reconnectPath(
                      policy,
                      id,
                      exit,
                      profileId: profile,
                    );
                    update(() => policy = next);
                  },
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byTooltip('Fit graph'));
        await tester.pumpAndSettle();
        final start = tester.getCenter(
          find.byTooltip(zapret ? 'Reconnect Zapret' : 'Reconnect Example'),
        );
        final end = tester.getCenter(find.byTooltip('Connect to Block'));
        final gesture = await tester.startGesture(start);
        await gesture.moveTo(start + const Offset(25, 0));
        await tester.pump();
        await gesture.moveTo(end);
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(attempts, zapret ? 0 : 1);
        expect(
          analyzePath(policy.paths.single).exit.exit,
          zapret ? ExitKind.direct : ExitKind.block,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'Canvas fits all endpoints and reconnects a path through handles',
    (tester) async {
      final path = createPath(
        name: 'Example',
        conditions: [const Condition(ConditionKind.domain, 'example.com')],
        exit: ExitKind.direct,
        priority: 0,
      );
      var policy = RoutingPolicy(paths: [path]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RoutingCanvas(
              policy: policy,
              profiles: const [],
              onMove: (_, _) async {},
              onEdit: (_) {},
              onReconnect: (id, exit, profile) async {
                policy = reconnectPath(policy, id, exit, profileId: profile);
              },
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Fit graph'));
      await tester.pumpAndSettle();
      final viewport = tester.getRect(find.byType(InteractiveViewer));
      final endpoint = tester.getRect(
        find.byKey(const ValueKey('canvas-node:exit:block')),
      );
      expect(viewport.contains(endpoint.topLeft), isTrue);
      expect(viewport.contains(endpoint.bottomRight), isTrue);
      final fittedWidth = tester
          .getRect(find.byKey(const ValueKey('canvas-node:exit:block')))
          .width;
      await tester.tap(find.byTooltip('Zoom in'));
      await tester.pumpAndSettle();
      expect(
        tester
            .getRect(find.byKey(const ValueKey('canvas-node:exit:block')))
            .width,
        closeTo(fittedWidth * 1.25, .01),
      );
      await tester.tap(find.byTooltip('Zoom out'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Reconnect Example'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Connect to Block'));
      await tester.pumpAndSettle();
      expect(analyzePath(policy.paths.single).exit.exit, ExitKind.block);
    },
  );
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
            onReconnect: (_, _, _) async {},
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
