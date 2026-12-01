import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/profile.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

void main() {
  test(
    'Android delegates system routes to VpnService and keeps policy exits',
    () {
      final policy = RoutingPolicy(
        paths: [
          createPath(
            name: 'Block example',
            conditions: const [
              Condition(ConditionKind.domain, 'blocked.example'),
              Condition(ConditionKind.ip, '192.0.2.8'),
            ],
            exit: ExitKind.block,
            priority: 0,
          ),
        ],
        defaultExit: ExitKind.direct,
      );
      final config = compileXrayConfig(
        policy,
        [],
        platform: XrayPlatform.android,
      );
      final inbounds = config['inbounds'] as List<Map<String, Object?>>;
      expect(inbounds.single['protocol'], 'tun');
      final settings = inbounds.single['settings'] as Map<String, Object?>;
      expect(settings['mtu'], 1500);
      expect(settings, isNot(contains('autoSystemRoutingTable')));
      expect(settings, isNot(contains('autoSystemWfpBlockLeak')));
      expect(settings, isNot(contains('autoOutboundsInterface')));
      final routing = config['routing'] as Map<String, Object?>;
      final rules = routing['rules'] as List<Map<String, Object?>>;
      expect(rules.map((rule) => rule['outboundTag']), [
        'block',
        'block',
        'direct',
      ]);
      expect(rules[0]['domain'], ['full:blocked.example']);
      expect(rules[1]['ip'], ['192.0.2.8']);
      expect(
        (config['outbounds'] as List<Map<String, Object?>>).map(
          (outbound) => outbound['protocol'],
        ),
        ['freedom', 'blackhole'],
      );
    },
  );

  test('manual VLESS fields use the same REALITY validation as links', () {
    VlessProfile build({
      String userId = '123e4567-e89b-12d3-a456-426614174000',
      String? id,
    }) => createManualVlessProfile(
      id: id,
      name: 'Home VPS',
      address: 'vpn.example.com',
      port: 443,
      userId: userId,
      serverName: 'front.example.com',
      publicKey: 'public-key',
      shortId: 'abcd',
      fingerprint: 'chrome',
      flow: 'xtls-rprx-vision',
      spiderX: '/',
    );
    final profile = build(id: 'same-id');
    expect(profile.id, 'same-id');
    expect(profile.name, 'Home VPS');
    expect(profile.endpoint, 'vpn.example.com:443');
    expect(profile.serverName, 'front.example.com');
    expect(profile.userId, '123e4567-e89b-12d3-a456-426614174000');
    expect(() => build(userId: 'invalid'), throwsFormatException);
  });

  test('service groups and IP ranges compile as alternative rules', () {
    final path = createPath(
      name: 'YouTube on one network',
      conditions: const [
        Condition(ConditionKind.serviceGroup, 'youtube'),
        Condition(ConditionKind.cidr, '192.0.2.0/24'),
      ],
      exit: ExitKind.direct,
      priority: 10,
    );
    final policy = RoutingPolicy(paths: [path]);
    final restored = RoutingPolicy.fromJson(policy.toJson());
    expect(
      analyzePath(restored.paths.single).selector.conditions.first.value,
      'youtube',
    );
    final rules =
        (compileXrayConfig(restored, [])['routing']
                as Map<String, Object?>)['rules']
            as List<Map<String, Object?>>;
    expect(rules.first['domain'], [
      'domain:youtube.com',
      'domain:youtu.be',
      'domain:youtube-nocookie.com',
      'domain:googlevideo.com',
      'domain:ytimg.com',
    ]);
    expect(rules.first.containsKey('ip'), isFalse);
    expect(rules[1]['ip'], ['192.0.2.0/24']);
    expect(rules[1].containsKey('domain'), isFalse);
    expect(rules.first['outboundTag'], 'direct');
    expect(
      () => validatePolicy(
        RoutingPolicy(
          paths: [
            createPath(
              name: 'Unknown group',
              conditions: const [
                Condition(ConditionKind.serviceGroup, 'unknown'),
              ],
              exit: ExitKind.direct,
              priority: 20,
            ),
          ],
        ),
      ),
      throwsFormatException,
    );
  });

  test('default VLESS outbound uses the selected profile and its flow', () {
    VlessProfile profile(String id, {required String flow}) => VlessProfile(
      id: id,
      name: id,
      address: '$id.example.com',
      port: 443,
      userId: '123e4567-e89b-12d3-a456-426614174000',
      serverName: 'front.example.com',
      publicKey: 'public-key',
      shortId: 'abcd',
      fingerprint: 'chrome',
      flow: flow,
      spiderX: '/',
    );
    final first = profile('first', flow: '');
    final chosen = profile('chosen', flow: 'xtls-rprx-vision');
    final policy = const RoutingPolicy().withDefaultExit(
      ExitKind.vless,
      profileId: chosen.id,
    );
    final config = compileXrayConfig(policy, [first, chosen]);
    final rules =
        (config['routing'] as Map<String, Object?>)['rules']
            as List<Map<String, Object?>>;
    expect(rules.last['outboundTag'], 'vless:chosen');
    final proxies = (config['outbounds'] as List<Map<String, Object?>>)
        .where((outbound) => (outbound['tag'] as String).startsWith('vless:'));
    expect(proxies.map((outbound) => outbound['tag']), ['vless:chosen']);
    final settings = proxies.single['settings'] as Map<String, Object?>;
    expect(settings['flow'], 'xtls-rprx-vision');
    expect(RoutingPolicy.fromJson(policy.toJson()).defaultProfileId, chosen.id);
    expect(() => compileXrayConfig(policy, [first]), throwsFormatException);
  });

  test('moving a path swaps only adjacent priorities and preserves IDs', () {
    RoutePath path(String name, int priority) => createPath(
      name: name,
      conditions: [Condition(ConditionKind.domain, '$name.example.com')],
      exit: ExitKind.direct,
      priority: priority,
    );
    final first = path('first', 10);
    final middle = path('middle', 20);
    final last = path('last', 30);
    final original = RoutingPolicy(paths: [last, first, middle]);
    final moved = movePath(original, last.id, -1);
    expect(moved.paths.firstWhere((item) => item.id == last.id).priority, 20);
    expect(moved.paths.firstWhere((item) => item.id == middle.id).priority, 30);
    expect(moved.paths.firstWhere((item) => item.id == first.id).priority, 10);
    expect(
      original.paths.firstWhere((item) => item.id == last.id).priority,
      30,
    );
    validatePolicy(moved);
    expect(identical(movePath(moved, first.id, -1), moved), isTrue);
  });

  test('VLESS import keeps REALITY connection fields', () {
    final profile = parseVlessUri(
      'vless://123e4567-e89b-12d3-a456-426614174000@vpn.example.com:443?security=reality&type=tcp&sni=www.example.com&pbk=public-key&sid=abcd&fp=chrome&flow=xtls-rprx-vision#Home',
    );
    expect(profile.name, 'Home');
    expect(profile.address, 'vpn.example.com');
    expect(profile.port, 443);
    expect(profile.serverName, 'www.example.com');
    expect(profile.publicKey, 'public-key');
    expect(profile.shortId, 'abcd');
    expect(profile.flow, 'xtls-rprx-vision');
  });

  test('graph allows Zapret before VLESS and rejects Block after Zapret', () {
    final path = createPath(
      name: 'Discord',
      conditions: [const Condition(ConditionKind.domain, 'discord.com')],
      exit: ExitKind.vless,
      priority: 10,
      profileId: 'p1',
      zapret: true,
    );
    final analysis = analyzePath(path);
    expect(analysis.processor?.processor, 'zapret');
    expect(analysis.exit.exit, ExitKind.vless);
    expect(
      () => analyzePath(
        createPath(
          name: 'Blocked Discord',
          conditions: const [Condition(ConditionKind.domain, 'discord.com')],
          exit: ExitKind.block,
          priority: 10,
          zapret: true,
        ),
      ),
      throwsFormatException,
    );
  });

  test('graph rejects a processor after the exit', () {
    final path = createPath(
      name: 'Discord',
      conditions: [const Condition(ConditionKind.domain, 'discord.com')],
      exit: ExitKind.direct,
      priority: 10,
      zapret: true,
    );
    final nodes = path.nodes;
    final invalid = RoutePath(
      id: path.id,
      name: path.name,
      enabled: true,
      priority: 10,
      nodes: nodes,
      edges: [
        GraphEdge(nodes[0].id, nodes[3].id),
        GraphEdge(nodes[3].id, nodes[2].id),
        GraphEdge(nodes[2].id, nodes[1].id),
      ],
    );
    expect(() => analyzePath(invalid), throwsFormatException);
  });

  test('Xray keeps all alternatives ahead of the next path', () {
    final profile = VlessProfile(
      id: 'p1',
      name: 'Home',
      address: 'vpn.example.com',
      port: 443,
      userId: '123e4567-e89b-12d3-a456-426614174000',
      serverName: 'www.example.com',
      publicKey: 'public-key',
      shortId: 'abcd',
      fingerprint: 'chrome',
      flow: 'xtls-rprx-vision',
      spiderX: '/',
    );
    final ru = createPath(
      name: 'RU',
      conditions: [
        const Condition(ConditionKind.geosite, 'category-ru'),
        const Condition(ConditionKind.geosite, 'deepseek'),
        const Condition(ConditionKind.geoip, 'ru'),
      ],
      exit: ExitKind.direct,
      priority: 20,
    );
    final chat = createPath(
      name: 'ChatGPT',
      conditions: [const Condition(ConditionKind.domain, 'chatgpt.com')],
      exit: ExitKind.vless,
      profileId: 'p1',
      priority: 10,
    );
    final config = compileXrayConfig(RoutingPolicy(paths: [ru, chat]), [
      profile,
    ]);
    final routing = config['routing'] as Map<String, Object?>;
    final rules = routing['rules'] as List<Map<String, Object?>>;
    expect(rules[0]['ruleTag'], 'route:0:${chat.id}');
    expect(rules[0]['outboundTag'], 'vless:p1');
    expect(rules[1]['domain'], ['geosite:category-ru', 'geosite:deepseek']);
    expect(rules[1].containsKey('ip'), isFalse);
    expect(rules[2]['ip'], ['geoip:ru']);
    expect(rules[2]['outboundTag'], 'direct');
    expect(rules[1]['ruleTag'], 'route:1:${ru.id}');
    expect(rules[2]['ruleTag'], 'route:2:${ru.id}');
    expect(rules.last['ruleTag'], 'default');
  });

  test('managed TUN DNS uses TCP after explicit routing rules', () {
    final blockedResolver = createPath(
      name: 'Block resolver',
      conditions: const [Condition(ConditionKind.ip, '1.1.1.1')],
      exit: ExitKind.block,
      priority: 1,
    );
    final policy = RoutingPolicy(paths: [blockedResolver]);
    final config = compileXrayConfig(policy, []);
    final rules =
        (config['routing'] as Map<String, Object?>)['rules']
            as List<Map<String, Object?>>;
    final outbounds = config['outbounds'] as List<Map<String, Object?>>;
    final dnsRule = rules[rules.length - 2];
    expect(rules.first['outboundTag'], 'block');
    expect(rules.last['outboundTag'], 'direct');
    expect(dnsRule['inboundTag'], ['system-tun']);
    expect(dnsRule['ip'], ['1.1.1.1', '8.8.8.8']);
    expect(dnsRule['port'], 53);
    expect(dnsRule['network'], 'udp');
    final dns = outbounds.singleWhere(
      (outbound) => outbound['tag'] == dnsRule['outboundTag'],
    );
    expect(dns['protocol'], 'dns');
    expect(dns['settings'], {
      'rewriteNetwork': 'tcp',
      'rules': [
        {'action': 'direct'},
      ],
    });
    final blocked = compileXrayConfig(policy.withDefaultExit(ExitKind.block), []);
    final blockedRules =
        (blocked['routing'] as Map<String, Object?>)['rules']
            as List<Map<String, Object?>>;
    expect(blockedRules.where((rule) => rule['port'] == 53), isEmpty);
  });

  test('Windows TUN config enables both default routes and the DNS guard', () {
    final config = compileXrayConfig(const RoutingPolicy(), []);
    final tun = (config['inbounds'] as List<Map<String, Object?>>).single;
    final settings = tun['settings'] as Map<String, Object?>;
    expect(settings['autoSystemRoutingTable'], ['0.0.0.0/0', '::/0']);
    expect(settings['autoOutboundsInterface'], 'auto');
    expect(settings['dns'], ['1.1.1.1', '8.8.8.8']);
    expect(settings['autoSystemWfpBlockLeak'], ['dns', 'misconfigtun']);
  });
}
