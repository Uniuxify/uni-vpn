import 'ip_address.dart';
import 'policy.dart';
import 'profile.dart';
import 'service_groups.dart';

const _tunDnsServers = ['1.1.1.1', '8.8.8.8'];
const _directDnsTag = 'direct-dns-tcp';

enum XrayPlatform { windows, android }

String _xrayIpMatch(String value) {
  final parts = value.split('/');
  var address = parts.first;
  if (address.contains('.')) {
    final ipv4Start = address.lastIndexOf(':') + 1;
    final octets = parseIpAddress(address.substring(ipv4Start))!;
    address = '${address.substring(0, ipv4Start)}${octets.join('.')}';
  }
  return parts.length == 1 ? address : '$address/${int.parse(parts.last)}';
}

Map<String, List<String>> _fieldForCondition(Condition condition) {
  final value = condition.matchValue;
  return switch (condition.kind) {
    ConditionKind.domain => {
      'domain': ['full:$value'],
    },
    ConditionKind.domainSuffix => {
      'domain': ['domain:$value'],
    },
    ConditionKind.serviceGroup => {
      'domain': [
        for (final suffix in serviceGroupById(value)!.domainSuffixes)
          'domain:$suffix',
      ],
    },
    ConditionKind.geosite => {
      'domain': ['geosite:$value'],
    },
    ConditionKind.ip || ConditionKind.cidr => {
      'ip': [_xrayIpMatch(value)],
    },
    ConditionKind.geoip => {
      'ip': ['geoip:$value'],
    },
    ConditionKind.protocol => {
      'protocol': [value],
    },
    ConditionKind.process => {
      'process': [value],
    },
  };
}

Map<String, Object?> compileXrayConfig(
  RoutingPolicy policy,
  List<VlessProfile> profiles, {
  XrayPlatform platform = XrayPlatform.windows,
}) {
  validatePolicy(policy);
  final rewriteDirectDns =
      platform == XrayPlatform.windows && policy.defaultExit == ExitKind.direct;
  final profileById = {for (final profile in profiles) profile.id: profile};
  final requiredIds = <String>{};
  for (final path in policy.paths.where((path) => path.enabled)) {
    final analysis = analyzePath(path);
    if (platform == XrayPlatform.android &&
        (analysis.processor != null ||
            analysis.selector.conditions.any(
              (condition) => condition.kind == ConditionKind.process,
            ))) {
      throw const FormatException(
        'Zapret and process name conditions are unavailable on Android.',
      );
    }
    final exit = analysis.exit;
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
    if (rewriteDirectDns)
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
      if (profile.flow == 'xtls-rprx-vision')
        // Apply Vision's UDP/443 restriction before dialing the VPS.
        'mux': {
          'enabled': true,
          'concurrency': -1,
          'xudpConcurrency': -1,
          'xudpProxyUDP443': 'reject',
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
  if (rewriteDirectDns) {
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
    'dns': {'servers': _tunDnsServers},
    'inbounds': [
      {
        'tag': 'system-tun',
        'protocol': 'tun',
        'settings': {
          'name': 'uni-vpn',
          'desc': 'Uni VPN',
          'mtu': 1500,
          if (platform == XrayPlatform.windows) ...{
            'gateway': ['172.19.0.1/16', 'fd00:19::1/64'],
            'dns': _tunDnsServers,
            'autoSystemRoutingTable': ['0.0.0.0/0', '::/0'],
            'autoOutboundsInterface': 'auto',
            'autoSystemWfpBlockLeak': ['dns', 'misconfigtun'],
          },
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
