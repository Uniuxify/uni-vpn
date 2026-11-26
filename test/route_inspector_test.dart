import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/route_inspector.dart';

void main() {
  test('Invalid destination inputs cannot produce a routing decision', () {
    const policy = RoutingPolicy();
    for (final value in ['https://example.com/', '.', '192.0.2.1']) {
      expect(
        () => inspectRoute(policy, domain: value),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            'Enter a domain name such as example.com.',
          ),
        ),
      );
    }
    expect(
      () => inspectRoute(policy, domain: 'example.com', ip: '192.0.2.999'),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'Enter a valid IPv4 or IPv6 address.',
        ),
      ),
    );
    expect(inspectRoute(policy, domain: ' EXAMPLE.COM. ').conclusive, isTrue);
    expect(inspectRoute(policy, ip: ' 2001:db8::1 ').conclusive, isTrue);
  });

  test(
    'service group inspector matches member domains with suffix boundaries',
    () {
      final path = createPath(
        name: 'Discord',
        conditions: const [Condition(ConditionKind.serviceGroup, 'discord')],
        exit: ExitKind.block,
        priority: 10,
      );
      final policy = RoutingPolicy(paths: [path]);
      expect(
        inspectRoute(policy, domain: 'cdn.discord.com').winner?.id,
        path.id,
      );
      expect(inspectRoute(policy, domain: 'discord.gg').winner?.id, path.id);
      expect(inspectRoute(policy, domain: 'notdiscord.com').winner, isNull);
      expect(inspectRoute(policy, ip: '192.0.2.1').conclusive, isFalse);
    },
  );

  test('route inspector honors priority and domain suffix boundaries', () {
    final broad = createPath(
      name: 'Example',
      conditions: [const Condition(ConditionKind.domainSuffix, 'example.com')],
      exit: ExitKind.direct,
      priority: 20,
    );
    final specific = createPath(
      name: 'Chat',
      conditions: [const Condition(ConditionKind.domain, 'chat.example.com')],
      exit: ExitKind.vless,
      profileId: 'p1',
      priority: 10,
    );
    final policy = RoutingPolicy(paths: [broad, specific]);
    expect(
      inspectRoute(policy, domain: 'chat.example.com').winner?.id,
      specific.id,
    );
    expect(
      inspectRoute(policy, domain: 'www.example.com').winner?.id,
      broad.id,
    );
    expect(inspectRoute(policy, domain: 'fakeexample.com').winner, isNull);
  });

  test('route inspector accepts a matching domain or IP independently', () {
    final path = createPath(
      name: 'RU',
      conditions: [
        const Condition(ConditionKind.domainSuffix, 'example.ru'),
        const Condition(ConditionKind.cidr, '192.0.2.0/24'),
      ],
      exit: ExitKind.direct,
      priority: 10,
    );
    final policy = RoutingPolicy(paths: [path]);
    expect(
      inspectRoute(
        policy,
        domain: 'www.example.ru',
        ip: '192.0.2.12',
      ).winner?.id,
      path.id,
    );
    expect(
      inspectRoute(
        policy,
        domain: 'www.example.ru',
        ip: '198.51.100.12',
      ).winner?.id,
      path.id,
    );
    expect(
      inspectRoute(policy, domain: 'other.test', ip: '192.0.2.12').winner?.id,
      path.id,
    );
    expect(
      inspectRoute(policy, domain: 'other.test', ip: '198.51.100.12').winner,
      isNull,
    );
    expect(inspectRoute(policy, domain: 'www.example.ru').conclusive, isTrue);
    expect(
      inspectRoute(policy, domain: 'other.test').uncertain.single.id,
      path.id,
    );
  });

  test('route inspector marks earlier geosite rules as uncertain', () {
    final geo = createPath(
      name: 'RU',
      conditions: [const Condition(ConditionKind.geosite, 'category-ru')],
      exit: ExitKind.direct,
      priority: 10,
    );
    final proxy = createPath(
      name: 'Chat',
      conditions: [const Condition(ConditionKind.domain, 'chatgpt.com')],
      exit: ExitKind.vless,
      profileId: 'p1',
      priority: 20,
    );
    final result = inspectRoute(
      RoutingPolicy(paths: [geo, proxy]),
      domain: 'chatgpt.com',
    );
    expect(result.winner?.id, proxy.id);
    expect(result.uncertain.single.id, geo.id);
    expect(result.conclusive, isFalse);
  });
}
