import 'policy.dart';
import 'profile.dart';
import 'route_inspector.dart';
import 'service_groups.dart';

class ZapretPlan {
  const ZapretPlan(this.domains);
  final List<String> domains;

  static ZapretPlan? fromPolicy(
    RoutingPolicy policy, {
    List<VlessProfile> profiles = const [],
  }) {
    validatePolicy(policy);
    final ordered = policy.paths.where((path) => path.enabled).toList()
      ..sort((a, b) => a.priority.compareTo(b.priority));
    final earlier = <Condition>[];
    final domains = <String>{};
    for (final path in ordered) {
      final analysis = analyzePath(path);
      final conditions = analysis.selector.conditions;
      if (analysis.processor == null) {
        earlier.addAll(conditions);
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
          domains.add('^$host');
        }
        earlier.addAll(conditions);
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
      final hosts = conditions.expand(
        (selector) => selector.kind == ConditionKind.serviceGroup
            ? serviceGroupById(selector.value.trim())!.domainSuffixes.map(
                (suffix) => Condition(ConditionKind.domainSuffix, suffix),
              )
            : [selector],
      );
      for (final host in hosts) {
        final name = host.value.trim().toLowerCase();
        if (!selectorCovers(earlier, [Condition(host.kind, name)])) {
          domains.add(host.kind == ConditionKind.domain ? '^$name' : name);
        }
      }
      earlier.addAll(conditions);
    }
    if (domains.isEmpty) return null;
    return ZapretPlan(domains.toList()..sort());
  }
}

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
    final inlineDomains = usesHostlist
        ? const <String>[]
        : _intersectHostScopes([
            if (usesGoogleList) ...googleDomains,
            for (final token in inlineLists)
              ...token.substring('--hostlist-domains='.length).split(','),
          ], plan.domains);
    if ((usesGoogleList || (!usesHostlist && inlineLists.isNotEmpty)) &&
        inlineDomains.isEmpty) {
      continue;
    }
    final discordOnly = group.any(
      (token) => token.startsWith('--filter-l7=discord'),
    );
    if (!usesHostlist &&
        inlineDomains.isEmpty &&
        !(discordOnly &&
            plan.domains.any(
              (domain) =>
                  !domain.startsWith('^') &&
                  _matchesSuffix(domain, 'discord.com'),
            ))) {
      continue;
    }
    final filtered = <String>[];
    var addedHostlist = false;
    for (final token in group) {
      if (token.startsWith('--hostlist-exclude=') ||
          token.startsWith('--ipset-exclude=')) {
        continue;
      }
      if (token.startsWith('--hostlist=') ||
          token.startsWith('--hostlist-domains=')) {
        if (!addedHostlist) {
          filtered.add(
            usesHostlist
                ? '--hostlist=$hostlistPath'
                : '--hostlist-domains=${inlineDomains.join(',')}',
          );
        }
        addedHostlist = true;
        continue;
      }
      filtered.add(token);
    }
    selected.add(filtered);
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
        (token.contains('^') && !token.startsWith('--hostlist-domains=')),
  )) {
    throw const FormatException('Zapret strategy uses unsupported variables.');
  }
  return result;
}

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
