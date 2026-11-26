import 'policy.dart';
import 'profile.dart';
import 'route_inspector.dart';
import 'service_groups.dart';

typedef _HostScope = ({List<String> include, List<String> exclude});

class ZapretPlan {
  const ZapretPlan(this.domains) : _scopes = const [];
  const ZapretPlan._(this.domains, this._scopes);
  final List<String> domains;
  final List<_HostScope> _scopes;

  static ZapretPlan? fromPolicy(
    RoutingPolicy policy, {
    List<VlessProfile> profiles = const [],
  }) {
    validatePolicy(policy);
    final ordered = policy.paths.where((path) => path.enabled).toList()
      ..sort((a, b) => a.priority.compareTo(b.priority));
    final earlier = <Condition>[];
    final earlierWithoutDirectZapret = <Condition>[];
    // Hosts with different exclusions must not share one Winws profile.
    final variants = <String, Set<String>>{};
    void include(String host, {List<String> excluded = const []}) {
      variants.putIfAbsent(excluded.join(','), () => {}).add(host);
    }

    for (final path in ordered) {
      final analysis = analyzePath(path);
      final conditions = analysis.selector.conditions;
      if (analysis.processor == null) {
        earlier.addAll(conditions);
        earlierWithoutDirectZapret.addAll(_hostConditions(conditions));
        continue;
      }
      if (analysis.exit.exit == ExitKind.vless) {
        if (!selectorCovers(earlier, conditions)) {
          final profile = profiles
              .where((item) => item.id == analysis.exit.profileId)
              .firstOrNull;
          final host = profile?.serverName.trim().toLowerCase();
          if (host == null ||
              !isValidCondition(Condition(ConditionKind.domain, host)) ||
              isValidCondition(Condition(ConditionKind.ip, host))) {
            throw FormatException(
              'Zapret path ${path.name} needs a proxy with a DNS name in its REALITY SNI field.',
            );
          }
          include('^$host');
        }
        earlier.addAll(conditions);
        earlierWithoutDirectZapret.addAll(_hostConditions(conditions));
        continue;
      }
      if (conditions.any(
        (condition) =>
            condition.kind != ConditionKind.domain &&
            condition.kind != ConditionKind.domainSuffix &&
            condition.kind != ConditionKind.serviceGroup,
      )) {
        throw FormatException(
          'Zapret path ${path.name} needs exact domains, domain suffixes, or service groups. Other selectors cannot be isolated by this WinDivert strategy.',
        );
      }
      for (final host in _hostConditions(conditions)) {
        if (selectorCovers(earlier, [host])) continue;
        final excluded = {
          for (final previous in earlierWithoutDirectZapret)
            if (selectorCovers([host], [previous])) _hostEntry(previous),
        }.toList()..sort();
        include(_hostEntry(host), excluded: excluded);
      }
      earlier.addAll(conditions);
    }
    if (variants.isEmpty) return null;
    final domains = {for (final variant in variants.values) ...variant}.toList()
      ..sort();
    if (variants.length == 1 && variants.containsKey('')) {
      return ZapretPlan(domains);
    }
    return ZapretPlan._(domains, [
      for (final entry in variants.entries)
        (
          include: entry.value.toList()..sort(),
          exclude: entry.key.isEmpty ? const [] : entry.key.split(','),
        ),
    ]);
  }
}

Iterable<Condition> _hostConditions(List<Condition> conditions) sync* {
  for (final condition in conditions) {
    final value = condition.value.trim().toLowerCase();
    switch (condition.kind) {
      case ConditionKind.domain:
      case ConditionKind.domainSuffix:
        yield Condition(condition.kind, value);
      case ConditionKind.serviceGroup:
        for (final suffix in serviceGroupById(value)!.domainSuffixes) {
          yield Condition(ConditionKind.domainSuffix, suffix);
        }
      default:
        break;
    }
  }
}

String _hostEntry(Condition condition) => condition.kind == ConditionKind.domain
    ? '^${condition.value}'
    : condition.value;

List<String> compileZapretStrategy(
  String batch,
  ZapretPlan plan, {
  required String binDirectory,
  required String hostlistPath,
  Iterable<String> googleDomains = const [],
}) {
  final lines = batch.split(RegExp(r'\r?\n'));
  final start = lines.indexWhere(
    (line) =>
        line.toLowerCase().contains('start ') &&
        line.toLowerCase().contains('winws.exe'),
  );
  if (start < 0) {
    throw const FormatException('Zapret strategy does not launch winws.');
  }
  final command = StringBuffer();
  for (var i = start; i < lines.length; i++) {
    final line = lines[i].trimRight();
    final continuation = line.endsWith('^');
    command.write(line.replaceFirst(RegExp(r'\^$'), ''));
    command.write(' ');
    if (!continuation) break;
  }
  final match = RegExp(
    r'winws\.exe"\s+(.*)$',
    caseSensitive: false,
  ).firstMatch(command.toString());
  if (match == null) {
    throw const FormatException('Zapret strategy command is invalid.');
  }
  final tokens = _splitCommandLine(match.group(1)!);
  if (tokens.any((token) => !token.startsWith('--'))) {
    throw const FormatException(
      'Zapret strategy contains an unsupported command.',
    );
  }
  final prefix = <String>[];
  final groups = <List<String>>[];
  var current = <String>[];
  for (final token in tokens) {
    if (token == '--new') {
      if (current.isNotEmpty) groups.add(current);
      current = [];
    } else if (groups.isEmpty && current.isEmpty && token.startsWith('--wf-')) {
      prefix.add(token);
    } else if (current.isEmpty && token.startsWith('--wf-')) {
      prefix.add(token);
    } else {
      current.add(token);
    }
  }
  if (current.isNotEmpty) groups.add(current);
  if (prefix.isEmpty || groups.isEmpty) {
    throw const FormatException('Zapret strategy has no filters.');
  }
  final selected = <List<String>>[];
  final scoped = plan._scopes.isNotEmpty;
  final scopes = scoped
      ? plan._scopes
      : [(include: plan.domains, exclude: const <String>[])];
  final discordHosts = serviceGroupById('discord')!.domainSuffixes;
  final fullDiscordScope = scopes.any(
    (scope) =>
        scope.exclude.isEmpty &&
        scope.include.toSet().containsAll(discordHosts),
  );
  for (final group in groups) {
    if (group.any(
      (token) => token.startsWith('--ipset=') || token.contains('%GameFilter'),
    )) {
      continue;
    }
    final fileLists = group.where((token) => token.startsWith('--hostlist='));
    final usesGoogleList = fileLists.contains(
      '--hostlist=%LISTS%list-google.txt',
    );
    if (usesGoogleList && fileLists.length != 1) {
      throw const FormatException(
        'Zapret strategy mixes incompatible domain lists.',
      );
    }
    final usesHostlist = fileLists.isNotEmpty && !usesGoogleList;
    final inlineLists = group
        .where((token) => token.startsWith('--hostlist-domains='))
        .toList();
    final filterHosts = [
      if (usesGoogleList) ...googleDomains,
      for (final token in inlineLists)
        ...token.substring('--hostlist-domains='.length).split(','),
    ];
    if (fileLists.isEmpty && inlineLists.isEmpty) {
      final discordOnly = group.any(
        (token) => token.startsWith('--filter-l7=discord'),
      );
      if (discordOnly && fullDiscordScope) {
        selected.add(group.where((token) => !_isExclusion(token)).toList());
      }
      continue;
    }
    for (final scope in scopes) {
      final hosts = usesHostlist
          ? scope.include
          : _intersectHostScopes(filterHosts, scope.include);
      if (hosts.isEmpty) continue;
      final filtered = <String>[];
      var addedHostlist = false;
      for (final token in group) {
        if (_isExclusion(token)) continue;
        if (token.startsWith('--hostlist=') ||
            token.startsWith('--hostlist-domains=')) {
          if (!addedHostlist) {
            filtered.add(
              usesHostlist && !scoped
                  ? '--hostlist=$hostlistPath'
                  : '--hostlist-domains=${hosts.join(',')}',
            );
            if (scope.exclude.isNotEmpty) {
              filtered.add(
                '--hostlist-exclude-domains=${scope.exclude.join(',')}',
              );
            }
            addedHostlist = true;
          }
          continue;
        }
        filtered.add(token);
      }
      selected.add(filtered);
    }
  }
  if (selected.isEmpty) {
    throw const FormatException('Zapret strategy has no compatible filters.');
  }
  final result = <String>[
    for (final token in prefix) _expand(token, binDirectory),
    for (var i = 0; i < selected.length; i++) ...[
      if (i > 0) '--new',
      for (final token in selected[i]) _expand(token, binDirectory),
    ],
  ];
  // Inline hostlists are rebuilt from validated scopes, including exact names.
  if (result.any(
    (token) =>
        token.contains('%') ||
        (token.contains('^') &&
            !token.startsWith('--hostlist-domains=') &&
            !token.startsWith('--hostlist-exclude-domains=')),
  )) {
    throw const FormatException('Zapret strategy uses unsupported variables.');
  }
  return result;
}

bool _isExclusion(String token) =>
    token.startsWith('--hostlist-exclude=') ||
    token.startsWith('--hostlist-exclude-domains=') ||
    token.startsWith('--ipset-exclude=');

bool _matchesSuffix(String host, String suffix) =>
    host == suffix || host.endsWith('.$suffix');

List<String> _intersectHostScopes(
  Iterable<String> domains,
  List<String> selected,
) {
  final scoped = <String>{};
  final label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  (String, bool) parse(String value) {
    final exact = value.startsWith('^');
    final host = (exact ? value.substring(1) : value).toLowerCase();
    final labels = host.split('.');
    if (host.length > 253 ||
        labels.length < 2 ||
        labels.any((part) => !label.hasMatch(part))) {
      throw const FormatException(
        'Zapret strategy has an unsupported host selector.',
      );
    }
    return (host, exact);
  }

  final scopes = selected.map(parse).toList();
  for (final value in domains) {
    final (host, exact) = parse(value);
    for (final (chosen, chosenExact) in scopes) {
      if (exact && chosenExact) {
        if (host == chosen) scoped.add('^$host');
      } else if (exact) {
        if (_matchesSuffix(host, chosen)) scoped.add('^$host');
      } else if (chosenExact) {
        if (_matchesSuffix(chosen, host)) scoped.add('^$chosen');
      } else if (_matchesSuffix(chosen, host)) {
        scoped.add(chosen);
      } else if (_matchesSuffix(host, chosen)) {
        scoped.add(host);
      }
    }
  }
  return scoped.toList()..sort();
}

String _expand(String token, String binDirectory) => token
    .replaceAll('^!', '!')
    .replaceAll('%BIN%', '$binDirectory\\')
    .replaceAll(RegExp(r',%GameFilter(?:TCP|UDP)%'), '')
    .replaceAll(RegExp(r'%GameFilter(?:TCP|UDP)%'), '');

List<String> _splitCommandLine(String input) {
  final tokens = <String>[];
  final current = StringBuffer();
  var quoted = false;
  for (final character in input.split('')) {
    if (character == '"') {
      quoted = !quoted;
    } else if (RegExp(r'\s').hasMatch(character) && !quoted) {
      if (current.isNotEmpty) {
        tokens.add(current.toString());
        current.clear();
      }
    } else {
      current.write(character);
    }
  }
  if (quoted) {
    throw const FormatException('Zapret strategy has an unterminated quote.');
  }
  if (current.isNotEmpty) tokens.add(current.toString());
  return tokens;
}
