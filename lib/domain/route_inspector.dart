import 'policy.dart';
import 'service_groups.dart';

enum RouteMatch { yes, no, unknown }

class RouteInspection {
  const RouteInspection({
    required this.winner,
    required this.uncertain,
    required this.defaultExit,
  });
  final RoutePath? winner;
  final List<RoutePath> uncertain;
  final ExitKind defaultExit;

  bool get conclusive => uncertain.isEmpty;
}

RouteInspection inspectRoute(
  RoutingPolicy policy, {
  String? domain,
  String? ip,
}) {
  validatePolicy(policy);
  final normalizedHost = domain?.trim().toLowerCase().replaceFirst(
    RegExp(r'\.$'),
    '',
  );
  final normalizedAddress = ip?.trim().toLowerCase();
  final host = normalizedHost == null || normalizedHost.isEmpty
      ? null
      : normalizedHost;
  final address = normalizedAddress == null || normalizedAddress.isEmpty
      ? null
      : normalizedAddress;
  if (host == null && address == null) {
    throw const FormatException('Enter a domain or IP address to inspect.');
  }
  final paths = policy.paths.where((path) => path.enabled).toList()
    ..sort((a, b) => a.priority.compareTo(b.priority));
  final uncertain = <RoutePath>[];
  for (final path in paths) {
    final conditions = analyzePath(path).selector.conditions;
    final matches = conditions.map(
      (condition) => _matches(condition, host, address),
    );
    if (matches.contains(RouteMatch.no)) continue;
    if (matches.contains(RouteMatch.unknown)) {
      uncertain.add(path);
      continue;
    }
    return RouteInspection(
      winner: path,
      uncertain: uncertain,
      defaultExit: policy.defaultExit,
    );
  }
  return RouteInspection(
    winner: null,
    uncertain: uncertain,
    defaultExit: policy.defaultExit,
  );
}

RouteMatch _matches(Condition condition, String? domain, String? ip) {
  final value = condition.value.toLowerCase();
  switch (condition.kind) {
    case ConditionKind.domain:
      return domain == null
          ? RouteMatch.unknown
          : (domain == value ? RouteMatch.yes : RouteMatch.no);
    case ConditionKind.domainSuffix:
      return domain == null
          ? RouteMatch.unknown
          : (domain == value || domain.endsWith('.$value')
                ? RouteMatch.yes
                : RouteMatch.no);
    case ConditionKind.serviceGroup:
      if (domain == null) return RouteMatch.unknown;
      return serviceGroupById(value)!.domainSuffixes
              .any((suffix) => domain == suffix || domain.endsWith('.$suffix'))
          ? RouteMatch.yes
          : RouteMatch.no;
    case ConditionKind.ip:
      return ip == null
          ? RouteMatch.unknown
          : (ip == value ? RouteMatch.yes : RouteMatch.no);
    case ConditionKind.cidr:
      if (ip == null) return RouteMatch.unknown;
      final network = value.split('/');
      final bits = int.parse(network[1]);
      final target = _ipv4(ip);
      final base = _ipv4(network[0]);
      if (target == null || base == null) return RouteMatch.unknown;
      final mask = bits == 0 ? 0 : (0xffffffff << (32 - bits)) & 0xffffffff;
      return (target & mask) == (base & mask) ? RouteMatch.yes : RouteMatch.no;
    case ConditionKind.geosite:
    case ConditionKind.geoip:
      return RouteMatch.unknown;
  }
}

int? _ipv4(String value) {
  final parts = value.split('.');
  if (parts.length != 4) return null;
  var result = 0;
  for (final part in parts) {
    final octet = int.tryParse(part);
    if (octet == null || octet < 0 || octet > 255) return null;
    result = (result << 8) | octet;
  }
  return result;
}
