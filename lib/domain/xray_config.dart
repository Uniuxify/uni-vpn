import 'policy.dart';
import 'profile.dart';
import 'service_groups.dart';

const _tunDnsServers = ['1.1.1.1', '8.8.8.8'];
const _directDnsTag = 'direct-dns-tcp';

Map<String, List<String>> _fieldForCondition(Condition condition) =>
    switch (condition.kind) {
      ConditionKind.domain => {
        'domain': ['full:${condition.value.toLowerCase()}'],
      },
      ConditionKind.domainSuffix => {
        'domain': ['domain:${condition.value.toLowerCase()}'],
      },
      ConditionKind.serviceGroup => {
        'domain': [
          for (final suffix in serviceGroupById(
            condition.value,
          )!.domainSuffixes)
            'domain:$suffix',
        ],
      },
      ConditionKind.geosite => {
        'domain': ['geosite:${condition.value.toLowerCase()}'],
      },
      ConditionKind.ip || ConditionKind.cidr => {
        'ip': [condition.value],
      },
      ConditionKind.geoip => {
        'ip': ['geoip:${condition.value.toLowerCase()}'],
      },
      ConditionKind.protocol => {
        'protocol': [condition.value.trim()],
      },
      ConditionKind.process => {
        'process': [condition.value.trim()],
      },
    };

Map<String, Object?> compileXrayConfig(
  RoutingPolicy policy,
  List<VlessProfile> profiles,
) {
  validatePolicy(policy);
  final profileById = {for (final profile in profiles) profile.id: profile};
  final requiredIds = <String>{};
  for (final path in policy.paths.where((path) => path.enabled)) {
    final exit = analyzePath(path).exit;
    if (exit.exit == ExitKind.vless) requiredIds.add(exit.profileId!);
  }
  if (policy.defaultExit == ExitKind.vless && policy.defaultProfileId == null) {
    throw const FormatException('Choose a proxy profile for Other in Routing.');
  }
  if (policy.defaultExit == ExitKind.vless &&
      !profileById.containsKey(policy.defaultProfileId)) {
    throw const FormatException('Default VLESS profile is missing.');
  }
  for (final id in requiredIds) {
    if (!profileById.containsKey(id)) {
      throw const FormatException(
        'A route references a missing VLESS profile.',
      );
    }
  }
  final outbounds = <Map<String, Object?>>[
    {'tag': 'direct', 'protocol': 'freedom'},
    {'tag': 'block', 'protocol': 'blackhole'},
    if (policy.defaultExit == ExitKind.direct)
      {
        'tag': _directDnsTag,
        'protocol': 'dns',
        'settings': {
          'rewriteNetwork': 'tcp',
          'rules': [
            {'action': 'direct'},
          ],
        },
      },
  ];
  for (final profile in profiles.where(
    (profile) =>
        requiredIds.contains(profile.id) ||
        profile.id == policy.defaultProfileId,
  )) {
    outbounds.add({
      'tag': 'vless:${profile.id}',
      'protocol': 'vless',
      'settings': {
        'address': profile.address,
        'port': profile.port,
        'id': profile.userId,
        'encryption': 'none',
        'flow': profile.flow,
      },
      'streamSettings': {
        'network': 'raw',
        'security': 'reality',
        'realitySettings': {
          'serverName': profile.serverName,
          'fingerprint': profile.fingerprint,
          'publicKey': profile.publicKey,
          'shortId': profile.shortId,
          'spiderX': profile.spiderX,
        },
      },
    });
  }
  final rules = <Map<String, Object?>>[];
  final orderedPaths = policy.paths.where((path) => path.enabled).toList()
    ..sort((a, b) => a.priority.compareTo(b.priority));
  for (final path in orderedPaths) {
    final analysis = analyzePath(path);
    final criteria = <String, Set<String>>{};
    for (final condition in analysis.selector.conditions) {
      final field = _fieldForCondition(condition).entries.single;
      criteria.putIfAbsent(field.key, () => <String>{}).addAll(field.value);
    }
    // Xray combines fields with AND and values within a field with OR.
    for (final field in criteria.entries) {
      rules.add({
        'type': 'field',
        field.key: field.value.toList(),
        'outboundTag': analysis.exit.exit == ExitKind.vless
            ? 'vless:${analysis.exit.profileId}'
            : analysis.exit.exit!.name,
        'ruleTag': analysis.processor == null
            ? 'route:${rules.length}:${path.id}'
            : 'zapret:${rules.length}',
      });
    }
  }
  final defaultTag = policy.defaultExit == ExitKind.vless
      ? 'vless:${policy.defaultProfileId}'
      : policy.defaultExit.name;
  if (policy.defaultExit == ExitKind.direct) {
    // Keep explicit policy routes ahead of the transport used by Other.
    rules.add({
      'type': 'field',
      'inboundTag': ['system-tun'],
      'ip': _tunDnsServers,
      'network': 'udp',
      'port': 53,
      'outboundTag': _directDnsTag,
      'ruleTag': 'default-dns',
    });
  }
  rules.add({
    'type': 'field',
    'network': 'tcp,udp',
    'outboundTag': defaultTag,
    'ruleTag': 'default',
  });
  return {
    'log': {'loglevel': 'info'},
    'dns': {
      'servers': _tunDnsServers,
    },
    'inbounds': [
      {
        'tag': 'system-tun',
        'protocol': 'tun',
        'settings': {
          'name': 'uni-vpn',
          'desc': 'Uni VPN',
          'mtu': 1500,
          'gateway': ['172.19.0.1/16', 'fd00:19::1/64'],
          'dns': _tunDnsServers,
          'autoSystemRoutingTable': ['0.0.0.0/0', '::/0'],
          'autoOutboundsInterface': 'auto',
          'autoSystemWfpBlockLeak': ['dns', 'misconfigtun'],
        },
        'sniffing': {
          'enabled': true,
          'destOverride': ['http', 'tls', 'quic'],
          'routeOnly': true,
        },
      },
    ],
    'outbounds': outbounds,
    'routing': {'domainStrategy': 'IPOnDemand', 'rules': rules},
  };
}
