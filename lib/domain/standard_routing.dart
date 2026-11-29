import 'policy.dart';
import 'routing_profiles.dart';

const standardRoutingId = 'builtin-standard';
const allProxyRoutingId = 'builtin-all-proxy';
const zapretOnlyRoutingId = 'builtin-zapret-only';

const builtInRoutingNames = {
  allProxyRoutingId: 'All Proxy',
  zapretOnlyRoutingId: 'Zapret Only',
  standardRoutingId: 'Smart Routing',
};

RoutingPolicy builtInRoutingPolicy(String id, {String? proxyId}) =>
    switch (id) {
      allProxyRoutingId => RoutingPolicy(
        defaultExit: ExitKind.vless,
        defaultProfileId: proxyId,
      ),
      zapretOnlyRoutingId => _zapretOnlyPolicy(),
      standardRoutingId => standardRoutingPolicy(proxyId: proxyId),
      _ => throw StateError('Only built-in routing profiles can be reset.'),
    };

RoutingProfiles withBuiltInRouting({
  RoutingProfiles? existing,
  RoutingPolicy? legacy,
  String? proxyId,
}) {
  final saved =
      existing?.profiles ??
      [
        if (legacy != null)
          NamedRoutingProfile(
            id: legacyRoutingProfileId,
            name: 'Current routing',
            policy: legacy,
          ),
      ];
  final reserved = builtInRoutingNames.values
      .map((name) => name.toLowerCase())
      .toSet();
  final usedNames = {
    ...reserved,
    for (final profile in saved) profile.name.toLowerCase(),
  };
  final profiles = <NamedRoutingProfile>[];
  for (final profile in saved) {
    var name = builtInRoutingNames[profile.id] ?? profile.name;
    if (!builtInRoutingNames.containsKey(profile.id) &&
        reserved.contains(name.toLowerCase())) {
      name = '${profile.name} (Custom)';
      for (var suffix = 2; usedNames.contains(name.toLowerCase()); suffix++) {
        name = '${profile.name} (Custom $suffix)';
      }
      usedNames.add(name.toLowerCase());
    }
    profiles.add(
      name == profile.name
          ? profile
          : NamedRoutingProfile(
              id: profile.id,
              name: name,
              policy: profile.policy,
            ),
    );
  }
  final present = profiles.map((profile) => profile.id).toSet();
  for (final entry in builtInRoutingNames.entries) {
    if (present.contains(entry.key)) continue;
    profiles.add(
      NamedRoutingProfile(
        id: entry.key,
        name: entry.value,
        policy: builtInRoutingPolicy(entry.key, proxyId: proxyId),
      ),
    );
  }
  if (existing != null &&
      profiles.length == saved.length &&
      profiles.indexed.every((item) => identical(item.$2, saved[item.$1]))) {
    return existing;
  }
  return RoutingProfiles(
    activeId:
        existing?.activeId ??
        (legacy == null ? standardRoutingId : legacyRoutingProfileId),
    profiles: profiles,
  );
}

RoutingPolicy _zapretOnlyPolicy() {
  const node = ZapretNode(id: 'zapret-only-processor', name: 'Zapret');
  return RoutingPolicy(
    paths: [
      createPath(
        existingId: 'zapret-only-discord',
        name: 'Discord',
        conditions: const [Condition(ConditionKind.serviceGroup, 'discord')],
        exit: ExitKind.direct,
        priority: 10,
        zapretNode: node,
      ),
      createPath(
        existingId: 'zapret-only-youtube',
        name: 'YouTube',
        conditions: const [Condition(ConditionKind.serviceGroup, 'youtube')],
        exit: ExitKind.direct,
        priority: 20,
        zapretNode: node,
      ),
    ],
    zapretNodes: const [node],
  );
}

RoutingPolicy standardRoutingPolicy({String? proxyId}) {
  final paths = <RoutePath>[];
  const processor = ZapretNode(id: 'standard-zapret', name: 'Zapret');
  void add(
    String id,
    String name,
    ConditionKind kind,
    String value, {
    List<Condition> alternatives = const [],
    ExitKind exit = ExitKind.direct,
    bool zapret = false,
  }) {
    paths.add(
      createPath(
        existingId: 'standard-$id',
        name: name,
        conditions: [Condition(kind, value), ...alternatives],
        exit: exit,
        priority: (paths.length + 1) * 10,
        zapretNode: zapret ? processor : null,
      ),
    );
  }

  add('bittorrent', 'BitTorrent', ConditionKind.protocol, 'bittorrent');
  add(
    'youtube',
    'YouTube',
    ConditionKind.serviceGroup,
    'youtube',
    zapret: true,
  );
  add(
    'discord',
    'Discord',
    ConditionKind.serviceGroup,
    'discord',
    zapret: true,
  );
  add(
    'ads',
    'Advertising',
    ConditionKind.geosite,
    'category-ads-all',
    exit: ExitKind.block,
  );
  add(
    'twitch',
    'Twitch and DeepSeek',
    ConditionKind.geosite,
    'twitch',
    alternatives: const [Condition(ConditionKind.geosite, 'deepseek')],
  );
  add('direct-ip', 'Direct IPv4 address', ConditionKind.ip, '91.149.221.214');
  add(
    'battle-net',
    'Battle.net and Hearthstone',
    ConditionKind.process,
    'Battle.net.exe',
    alternatives: const [Condition(ConditionKind.process, 'Hearthstone.exe')],
  );
  add('private-ip', 'Private addresses', ConditionKind.geoip, 'private');
  add('private-domain', 'Private domains', ConditionKind.geosite, 'private');
  add('ru-domain', 'Russian domains', ConditionKind.geosite, 'category-ru');
  add('ru-ip', 'Russian addresses', ConditionKind.geoip, 'ru');
  return RoutingPolicy(
    defaultExit: ExitKind.vless,
    defaultProfileId: proxyId,
    paths: paths,
    zapretNodes: const [processor],
  );
}
