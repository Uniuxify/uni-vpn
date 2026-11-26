import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/route_inspector.dart';

RoutePath rule(String name, int priority, List<Condition> conditions) =>
    createPath(
      name: name,
      priority: priority,
      conditions: conditions,
      exit: ExitKind.direct,
    );

void main() {
  test('Earlier suffix and network rules shadow only contained paths in priority order', () {
    final broad = rule('Broad', 0, [
      const Condition(ConditionKind.domainSuffix, 'example.com'),
    ]);
    final narrow = rule('Narrow', 1, [
      const Condition(ConditionKind.domain, 'www.example.com'),
    ]);
    final other = rule('Boundary', 2, [
      const Condition(ConditionKind.domain, 'notexample.com'),
    ]);
    expect(shadowedPaths(RoutingPolicy(paths: [other, narrow, broad])), {
      narrow.id: broad,
    });
    expect(
      shadowedPaths(
        RoutingPolicy(paths: [broad.copyWith(enabled: false), narrow]),
      ),
      isEmpty,
    );
    expect(
      shadowedPaths(
        RoutingPolicy(paths: [broad.copyWith(priority: 3), narrow]),
      ),
      isEmpty,
    );
    final net = rule('Network', 0, [
      const Condition(ConditionKind.cidr, '192.0.2.128/25'),
    ]);
    final subnet = rule('Subnet', 1, [
      const Condition(ConditionKind.cidr, '192.0.2.192/26'),
    ]);
    final outside = rule('Outside', 2, [
      const Condition(ConditionKind.ip, '192.0.2.127'),
    ]);
    expect(shadowedPaths(RoutingPolicy(paths: [net, subnet, outside])), {
      subnet.id: net,
    });
  });

  test(
    'An earlier path must cover every alternative to shadow a later path',
    () {
      final alternatives = rule('Alternatives', 0, [
        const Condition(ConditionKind.domainSuffix, 'example.com'),
        const Condition(ConditionKind.cidr, '192.0.2.0/24'),
      ]);
      final domain = rule('Domain only', 1, [
        const Condition(ConditionKind.domain, 'www.example.com'),
      ]);
      final geo = rule('Category', 2, [
        const Condition(ConditionKind.geosite, 'category-ru'),
      ]);
      final site = rule('Site', 3, [
        const Condition(ConditionKind.domain, 'example.ru'),
      ]);
      final partial = rule('Partially covered', 4, [
        const Condition(ConditionKind.domain, 'www.example.com'),
        const Condition(ConditionKind.domain, 'elsewhere.test'),
      ]);
      expect(
        shadowedPaths(
          RoutingPolicy(paths: [alternatives, domain, geo, site, partial]),
        ),
        {domain.id: alternatives},
      );
      final group = rule('Discord', 0, [
        const Condition(ConditionKind.serviceGroup, 'discord'),
      ]);
      final endpoint = rule('Discord endpoint', 1, [
        const Condition(ConditionKind.domainSuffix, 'cdn.discord.com'),
      ]);
      expect(shadowedPaths(RoutingPolicy(paths: [group, endpoint])), {
        endpoint.id: group,
      });
    },
  );
}
