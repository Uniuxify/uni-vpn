import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

void main() {
  test(
    'Reconnection changes only the selected exit and rejects Zapret to block',
    () {
      final first = createPath(
        name: 'First',
        conditions: [const Condition(ConditionKind.domain, 'example.com')],
        exit: ExitKind.direct,
        priority: 0,
      );
      final second = createPath(
        name: 'Second',
        conditions: [const Condition(ConditionKind.domain, 'discord.com')],
        exit: ExitKind.direct,
        priority: 1,
        zapret: true,
      );
      final policy = RoutingPolicy(paths: [first, second])
          .withNodePosition('pc', const NodePosition(10, 20));
      final next = reconnectPath(policy, first.id, ExitKind.block);
      expect(analyzePath(next.paths.first).exit.exit, ExitKind.block);
      expect(next.paths.last.toJson(), second.toJson());
      expect(next.paths.first.edges, first.edges);
      expect(next.paths.first.priority, 0);
      expect(next.nodePositions['pc']!.x, 10);
      expect(analyzePath(policy.paths.first).exit.exit, ExitKind.direct);
      expect(
        () => reconnectPath(policy, second.id, ExitKind.block),
        throwsFormatException,
      );
      expect(
        () => reconnectPath(policy, first.id, ExitKind.vless),
        throwsFormatException,
      );
    },
  );
  test(
    'Canvas layout survives reload and policy edits without changing routing',
    () {
      final original = RoutingPolicy(
        paths: [
          createPath(
            name: 'Example',
            conditions: [const Condition(ConditionKind.domain, 'example.com')],
            exit: ExitKind.block,
            priority: 0,
          ),
        ],
      );
      final moved = original.withNodePosition(
        'pc',
        const NodePosition(120, 230),
      );
      final loaded = RoutingPolicy.fromJson(
        jsonDecode(jsonEncode(moved.toJson())) as Map<String, dynamic>,
      );
      expect(loaded.nodePositions['pc']!.x, 120);
      expect(loaded.nodePositions['pc']!.y, 230);
      expect(loaded.copyWith(paths: []).nodePositions['pc']!.x, 120);
      expect(
        loaded.withDefaultExit(ExitKind.block).nodePositions['pc']!.y,
        230,
      );
      expect(compileXrayConfig(loaded, []), compileXrayConfig(original, []));
      expect(original.nodePositions, isEmpty);
    },
  );

  test(
    'Legacy policies load without layout and corrupt coordinates are rejected',
    () {
      final json = const RoutingPolicy().toJson()..remove('nodePositions');
      expect(RoutingPolicy.fromJson(json).nodePositions, isEmpty);
      for (final coordinate in [-1.0, double.infinity, double.nan, 10001.0]) {
        expect(
          () => const RoutingPolicy().withNodePosition(
            'pc',
            NodePosition(coordinate, 0),
          ),
          throwsFormatException,
        );
        expect(
          () => NodePosition.fromJson({'x': 0, 'y': coordinate}),
          throwsFormatException,
        );
      }
    },
  );
}
