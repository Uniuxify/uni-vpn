import 'policy.dart';
import 'routing_profiles.dart';

const standardRoutingId = 'builtin-standard';

const standardRoutingNotes =
    'The v2rayN DNS-only rules use its own DNS inbounds. Uni VPN uses its Windows TUN DNS settings for this profile.';

RoutingProfiles withStandardRouting({
  RoutingProfiles? existing,
  RoutingPolicy? legacy,
  String? proxyId,
}) {
  if (existing != null &&
      existing.profiles.any((profile) => profile.id == standardRoutingId)) {
    return existing;
  }
  final profiles =
      existing?.profiles ??
      [
        if (legacy != null)
          NamedRoutingProfile(
            id: legacyRoutingProfileId,
            name: 'Current routing',
            policy: legacy,
          ),
      ];
  final names = {for (final profile in profiles) profile.name.toLowerCase()};
  var name = 'Standard';
  for (var suffix = 2; names.contains(name.toLowerCase()); suffix++) {
    name = 'Standard ($suffix)';
  }
  return RoutingProfiles(
    activeId:
        existing?.activeId ??
        (legacy == null ? standardRoutingId : legacyRoutingProfileId),
    profiles: [
      ...profiles,
      NamedRoutingProfile(
        id: standardRoutingId,
        name: name,
        policy: standardRoutingPolicy(proxyId: proxyId),
      ),
    ],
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
    ExitKind exit = ExitKind.direct,
    bool zapret = false,
  }) {
    paths.add(
      createPath(
        existingId: 'standard-$id',
        name: name,
        conditions: [Condition(kind, value)],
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
  add('twitch', 'Twitch', ConditionKind.geosite, 'twitch');
  add('deepseek', 'DeepSeek', ConditionKind.geosite, 'deepseek');
  add('direct-ip', 'Direct IPv4 address', ConditionKind.ip, '91.149.221.214');
  add('battle-net', 'Battle.net', ConditionKind.process, 'Battle.net.exe');
  add('hearthstone', 'Hearthstone', ConditionKind.process, 'Hearthstone.exe');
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
