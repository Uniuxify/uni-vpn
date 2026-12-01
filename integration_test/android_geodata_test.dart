import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:uni_vpn_client/application/geodata_loader.dart';
import 'package:uni_vpn_client/application/rule_data_validator.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/route_inspector.dart';

RoutingPolicy _blockingPolicy(Condition condition) => RoutingPolicy(
  paths: [
    createPath(
      name: 'Block category',
      conditions: [condition],
      exit: ExitKind.block,
      priority: 0,
    ),
  ],
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const youtube = Condition(ConditionKind.geosite, 'youtube');
  const private = Condition(ConditionKind.geoip, 'private');

  testWidgets(
    'Embedded Xray accepts bundled categories and rejects a missing category',
    (tester) async {
      final validator = createRuleDataValidator();
      await validator.validate(_blockingPolicy(youtube));
      await validator.validate(_blockingPolicy(private));
      await expectLater(
        validator.validate(
          _blockingPolicy(
            const Condition(ConditionKind.geosite, 'uni-vpn-nonexistent'),
          ),
        ),
        throwsFormatException,
      );
    },
    skip: !Platform.isAndroid,
  );

  testWidgets(
    'Android Route Inspector applies the bundled domain and IP categories',
    (tester) async {
      final loader = createGeoDataLoader();
      final sitePolicy = _blockingPolicy(youtube);
      final siteData = await loader.load(sitePolicy);
      expect(
        inspectRoute(
          sitePolicy,
          domain: 'www.youtube.com',
          categoryMatch: siteData.match,
        ).winner?.id,
        sitePolicy.paths.single.id,
      );

      final ipPolicy = _blockingPolicy(private);
      final ipData = await loader.load(ipPolicy);
      expect(
        inspectRoute(
          ipPolicy,
          ip: '192.168.1.15',
          categoryMatch: ipData.match,
        ).winner?.id,
        ipPolicy.paths.single.id,
      );
      final outside = inspectRoute(
        ipPolicy,
        ip: '8.8.8.8',
        categoryMatch: ipData.match,
      );
      expect(outside.conclusive, isTrue);
      expect(outside.winner, isNull);
      expect(outside.defaultExit, ExitKind.direct);
    },
    skip: !Platform.isAndroid,
  );
}
