import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

void main() {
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
