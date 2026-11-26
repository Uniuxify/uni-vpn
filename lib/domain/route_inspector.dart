import 'policy.dart';
import 'service_groups.dart';
import 'ip_address.dart';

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
  RouteMatch Function(Condition, String?, String?)? categoryMatch,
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
      (condition) => _matches(condition, host, address, categoryMatch),
    );
    if (matches.contains(RouteMatch.yes)) {
      return RouteInspection(
        winner: path,
        uncertain: uncertain,
        defaultExit: policy.defaultExit,
      );
    }
    if (matches.contains(RouteMatch.unknown)) uncertain.add(path);
  }
  return RouteInspection(
    winner: null,
    uncertain: uncertain,
    defaultExit: policy.defaultExit,
  );
}

RouteMatch _matches(
  Condition condition,
  String? domain,
  String? ip, [
  RouteMatch Function(Condition, String?, String?)? categoryMatch,
]) {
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
          : (ipInNetwork(ip, value, value.contains(':') ? 128 : 32)
                ? RouteMatch.yes
                : RouteMatch.no);
    case ConditionKind.cidr:
      if (ip == null) return RouteMatch.unknown;
      final network = value.split('/');
      final bits = int.parse(network[1]);
      if (parseIpAddress(ip) == null) return RouteMatch.unknown;
      return ipInNetwork(ip, network[0], bits) ? RouteMatch.yes : RouteMatch.no;
    case ConditionKind.geosite:
    case ConditionKind.geoip:
      return categoryMatch?.call(condition, domain, ip) ?? RouteMatch.unknown;
    case ConditionKind.process:
    case ConditionKind.protocol:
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

/// Returns only proven containment by a single earlier enabled path.
/// Absence from this map does not prove that paths never overlap.
Map<String, RoutePath> shadowedPaths(RoutingPolicy policy) {
  validatePolicy(policy);
  final ordered = policy.paths.where((path) => path.enabled).toList()
    ..sort((a, b) => a.priority.compareTo(b.priority));
  final result = <String, RoutePath>{};
  for (var index = 0; index < ordered.length; index++) {
    final later = analyzePath(ordered[index]).selector.conditions;
    for (final earlier in ordered.take(index)) {
      final conditions = analyzePath(earlier).selector.conditions;
      if (selectorCovers(conditions, later)) {
        result[ordered[index].id] = earlier;
        break;
      }
    }
  }
  return result;
}

bool selectorCovers(List<Condition> broad, List<Condition> narrow) =>
    narrow.every(
      (candidate) => broad.any((condition) => _covers(condition, candidate)),
    );

bool _covers(Condition broad, Condition narrow) {
  final a = broad.value.toLowerCase();
  final b = narrow.value.toLowerCase();
  if (broad.kind == narrow.kind &&
      (broad.kind == ConditionKind.process
          ? broad.value == narrow.value
          : a == b)) {
    return true;
  }
  List<String>? domains(Condition condition) => switch (condition.kind) {
    ConditionKind.domainSuffix => [condition.value.toLowerCase()],
    ConditionKind.serviceGroup => serviceGroupById(
      condition.value.toLowerCase(),
    )!.domainSuffixes,
    _ => null,
  };
  final suffixes = domains(broad);
  if (suffixes != null) {
    final candidates = narrow.kind == ConditionKind.domain
        ? [b]
        : domains(narrow);
    return candidates != null &&
        candidates.every(
          (candidate) => suffixes.any(
            (suffix) => candidate == suffix || candidate.endsWith('.$suffix'),
          ),
        );
  }
  if (broad.kind == ConditionKind.cidr) {
    if (narrow.kind == ConditionKind.ip) {
      return _matches(broad, null, b) == RouteMatch.yes;
    }
    if (narrow.kind == ConditionKind.cidr) {
      final first = a.split('/');
      final second = b.split('/');
      if (_ipv4(first[0]) == null || _ipv4(second[0]) == null) return false;
      return int.parse(first[1]) <= int.parse(second[1]) &&
          _matches(broad, null, second[0]) == RouteMatch.yes;
    }
  }
  return false;
}
