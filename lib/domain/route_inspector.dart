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
  final normalizedHost = domain?.trim().toLowerCase();
  final normalizedAddress = ip?.trim().toLowerCase();
  final host = normalizedHost == null || normalizedHost.isEmpty
      ? null
      : normalizedHost.replaceFirst(RegExp(r'\.$'), '');
  final address = normalizedAddress == null || normalizedAddress.isEmpty
      ? null
      : normalizedAddress;
  if (host == null && address == null) {
    throw const FormatException('Enter a domain or IP address to inspect.');
  }
  if (host != null &&
      (!isValidCondition(Condition(ConditionKind.domain, host)) ||
          parseIpAddress(host) != null)) {
    throw const FormatException('Enter a domain name such as example.com.');
  }
  if (address != null && parseIpAddress(address) == null) {
    throw const FormatException('Enter a valid IPv4 or IPv6 address.');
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
      return ipInNetwork(ip, network[0], bits) ? RouteMatch.yes : RouteMatch.no;
    case ConditionKind.geosite:
    case ConditionKind.geoip:
      return categoryMatch?.call(condition, domain, ip) ?? RouteMatch.unknown;
    case ConditionKind.process:
    case ConditionKind.protocol:
      return RouteMatch.unknown;
  }
}

/// Reports a proven intersection with an earlier enabled path. Prefer full
/// containment when one earlier path covers all of the later path's conditions.
Map<String, ({RoutePath earlier, bool shadowed})> pathConflicts(
  RoutingPolicy policy,
) {
  validatePolicy(policy);
  final ordered = policy.paths.where((path) => path.enabled).toList()
    ..sort((a, b) => a.priority.compareTo(b.priority));
  final selectors = ordered
      .map(
        (path) => _expandGroups(analyzePath(path).selector.conditions).toList(),
      )
      .toList();
  final result = <String, ({RoutePath earlier, bool shadowed})>{};
  for (var index = 0; index < ordered.length; index++) {
    final id = ordered[index].id;
    final later = selectors[index];
    for (var previous = 0; previous < index; previous++) {
      final earlier = selectors[previous];
      if (_selectorCovers(earlier, later)) {
        result[id] = (earlier: ordered[previous], shadowed: true);
        break;
      }
      if (!result.containsKey(id) &&
          earlier.any(
            (a) => later.any((b) => _covers(a, b) || _covers(b, a)),
          )) {
        result[id] = (earlier: ordered[previous], shadowed: false);
      }
    }
  }
  return result;
}

Iterable<Condition> _expandGroups(List<Condition> conditions) sync* {
  for (final condition in conditions) {
    if (condition.kind == ConditionKind.serviceGroup) {
      for (final suffix in serviceGroupById(
        condition.value.trim(),
      )!.domainSuffixes) {
        yield Condition(ConditionKind.domainSuffix, suffix);
      }
    } else {
      yield condition;
    }
  }
}

bool selectorCovers(List<Condition> broad, List<Condition> narrow) =>
    _selectorCovers(_expandGroups(broad).toList(), _expandGroups(narrow));

bool _selectorCovers(List<Condition> broad, Iterable<Condition> narrow) =>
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
  if (broad.kind == ConditionKind.domainSuffix &&
      (narrow.kind == ConditionKind.domain ||
          narrow.kind == ConditionKind.domainSuffix)) {
    return b == a || b.endsWith('.$a');
  }
  if ((broad.kind == ConditionKind.ip || broad.kind == ConditionKind.cidr) &&
      (narrow.kind == ConditionKind.ip || narrow.kind == ConditionKind.cidr)) {
    final first = a.split('/');
    final second = b.split('/');
    final firstBits = _prefix(first);
    return firstBits <= _prefix(second) &&
        ipInNetwork(second.first, first.first, firstBits);
  }
  return false;
}

int _prefix(List<String> network) => network.length == 2
    ? int.parse(network.last)
    : (network.first.contains(':') ? 128 : 32);
