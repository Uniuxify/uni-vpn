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
      const Condition(ConditionKind.domainSuffix, ' EXAMPLE.com '),
    ]);
    final narrow = rule('Narrow', 1, [
      const Condition(ConditionKind.domain, 'www.example.com'),
    ]);
    final other = rule('Boundary', 2, [
      const Condition(ConditionKind.domain, 'notexample.com'),
    ]);
    expect(pathConflicts(RoutingPolicy(paths: [other, narrow, broad])), {
      narrow.id: (earlier: broad, shadowed: true),
    });
    expect(
      pathConflicts(
        RoutingPolicy(paths: [broad.copyWith(enabled: false), narrow]),
      ),
      isEmpty,
    );
    expect(
      pathConflicts(
        RoutingPolicy(paths: [broad.copyWith(priority: 3), narrow]),
      ),
      {broad.id: (earlier: narrow, shadowed: false)},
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
    expect(pathConflicts(RoutingPolicy(paths: [net, subnet, outside])), {
      subnet.id: (earlier: net, shadowed: true),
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
        pathConflicts(
          RoutingPolicy(paths: [alternatives, domain, geo, site, partial]),
        ),
        {
          domain.id: (earlier: alternatives, shadowed: true),
          partial.id: (earlier: alternatives, shadowed: false),
        },
      );
      final group = rule('Discord', 0, [
        const Condition(ConditionKind.serviceGroup, 'discord'),
      ]);
      final endpoint = rule('Discord endpoint', 1, [
        const Condition(ConditionKind.domainSuffix, 'cdn.discord.com'),
      ]);
      expect(pathConflicts(RoutingPolicy(paths: [group, endpoint])), {
        endpoint.id: (earlier: group, shadowed: true),
      });
    },
  );

  test('An exact service host overlaps the later group', () {
    final earlier = rule('Voice host', 0, [
      const Condition(ConditionKind.domain, 'voice.discord.media'),
    ]);
    final group = rule('Discord group', 1, [
      const Condition(ConditionKind.serviceGroup, 'discord'),
    ]);
    expect(pathConflicts(RoutingPolicy(paths: [earlier, group])), {
      group.id: (earlier: earlier, shadowed: false),
    });
  });

  test('IPv6 networks shadow contained addresses and networks only', () {
    final network = rule('IPv6 network', 0, [
      const Condition(ConditionKind.cidr, '2001:db8:1::/48'),
    ]);
    final subnet = rule('IPv6 subnet', 1, [
      const Condition(ConditionKind.cidr, '2001:0DB8:1:2::/64'),
    ]);
    final outside = rule('Outside network', 2, [
      const Condition(ConditionKind.ip, '2001:db8:10::1'),
    ]);
    final otherFamily = rule('IPv4 only', 3, [
      const Condition(ConditionKind.cidr, '192.0.2.0/24'),
    ]);
    expect(
      pathConflicts(
        RoutingPolicy(paths: [network, subnet, outside, otherFamily]),
      ),
      {subnet.id: (earlier: network, shadowed: true)},
    );
  });
}
