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
    final earlier = <List<Condition>>[];
    final domains = <String>{};
    for (final path in ordered) {
      final analysis = analyzePath(path);
      final conditions = analysis.selector.conditions;
      if (analysis.processor == null) {
        earlier.add(conditions);
        continue;
      }
      if (analysis.exit.exit == ExitKind.vless) {
        if (!earlier.any((selector) => selectorCovers(selector, conditions))) {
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
        earlier.add(conditions);
        continue;
      }
      if (conditions.length != 1 ||
          (conditions.single.kind != ConditionKind.domainSuffix &&
              conditions.single.kind != ConditionKind.serviceGroup)) {
        throw FormatException(
          'Zapret path ${path.name} needs one domain suffix or service group selector. Other selectors cannot be isolated by this WinDivert strategy.',
        );
      }
      final selector = conditions.single;
      final suffixes = selector.kind == ConditionKind.serviceGroup
          ? serviceGroupById(selector.value)!.domainSuffixes
          : [selector.value.toLowerCase()];
      for (final suffix in suffixes) {
        final member = [Condition(ConditionKind.domainSuffix, suffix)];
        if (!earlier.any((conditions) => selectorCovers(conditions, member))) {
          domains.add(suffix);
        }
      }
      earlier.add(conditions);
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
        : _intersectHostSuffixes([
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
                  domain == 'discord.com' || domain.endsWith('.discord.com'),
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
  if (result.any((token) => token.contains('%') || token.contains('^'))) {
    throw const FormatException('Zapret strategy uses unsupported variables.');
  }
  return result;
}

List<String> _intersectHostSuffixes(
  Iterable<String> domains,
  List<String> selected,
) {
  final scoped = <String>{};
  final label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  for (final value in domains) {
    final domain = value.toLowerCase();
    final labels = domain.split('.');
    if (domain.length > 253 ||
        labels.length < 2 ||
        labels.any((part) => !label.hasMatch(part))) {
      throw const FormatException(
        'Zapret strategy has an unsupported host selector.',
      );
    }
    for (final chosen in selected) {
      if (chosen == domain || chosen.endsWith('.$domain')) {
        scoped.add(chosen);
      } else if (domain.endsWith('.$chosen')) {
        scoped.add(domain);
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
