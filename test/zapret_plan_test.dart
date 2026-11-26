import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/profile.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';
import 'package:uni_vpn_client/domain/zapret_plan.dart';

const strategy = '''
@echo off
start "zapret: general" /min "%BIN%winws.exe" --wf-tcp=80,443,%GameFilterTCP% --wf-udp=443,%GameFilterUDP% ^
--filter-udp=443 --hostlist="%LISTS%list-general.txt" --dpi-desync=fake --new ^
--filter-tcp=443 --hostlist="%LISTS%list-general.txt" --hostlist-exclude="%LISTS%list-exclude.txt" --dpi-desync=multisplit --dpi-desync-split-seqovl-pattern="%BIN%fake.bin" --new ^
--filter-tcp=443 --hostlist="%LISTS%list-general.txt" --ipset="%LISTS%ipset-all.txt" --dpi-desync=fake --new ^
--filter-tcp=%GameFilterTCP% --ipset="%LISTS%ipset-all.txt" --dpi-desync=fake
''';

void main() {
  test(
    'Shared proxy exit survives reload and scopes Zapret to the outer SNI',
    () {
      final profile = parseVlessUri(
        'vless://123e4567-e89b-12d3-a456-426614174000@vpn.example.com:443?security=reality&sni=front.example.com&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA#Proxy',
      );
      final node = ZapretNode(id: 'shared', name: 'Shared');
      final policy = RoutingPolicy(
        zapretNodes: [node],
        paths: [
          for (final value in ['site.example', 'chat.example'])
            createPath(
              name: value,
              conditions: [Condition(ConditionKind.domainSuffix, value)],
              exit: node.exit,
              zapretNode: node,
              priority: value == 'site.example' ? 10 : 20,
            ),
        ],
      );
      final changed = setZapretNode(
        policy,
        ZapretNode(
          id: node.id,
          name: node.name,
          exit: ExitKind.vless,
          profileId: profile.id,
        ),
      );
      final reloaded = RoutingPolicy.fromJson(changed.toJson());
      final config = compileXrayConfig(reloaded, [profile]);
      final rules =
          (config['routing'] as Map<String, Object?>)['rules']
              as List<Map<String, Object?>>;
      expect(rules.take(2).map((rule) => rule['outboundTag']), [
        'vless:${profile.id}',
        'vless:${profile.id}',
      ]);
      expect(reloaded.availableZapretNodes.single.id, node.id);
      expect(ZapretPlan.fromPolicy(reloaded, profiles: [profile])?.domains, [
        '^front.example.com',
      ]);
      expect(ZapretPlan.fromPolicy(policy)?.domains, [
        'chat.example',
        'site.example',
      ]);
      expect(() => ZapretPlan.fromPolicy(reloaded), throwsFormatException);
    },
  );
  test(
    'Zapret keeps the Google TCP profile within its original host scope',
    () {
      const batch = '''
start "zapret" /min "%BIN%winws.exe" --wf-tcp=443 ^
--filter-tcp=443 --hostlist="%LISTS%list-google.txt" --ip-id=zero --new ^
--filter-tcp=80,443 --hostlist="%LISTS%list-general.txt" --dpi-desync=fake
''';
      List<String> compile(List<String> domains) => compileZapretStrategy(
        batch,
        ZapretPlan(domains),
        binDirectory: r'C:\Zapret\bin',
        hostlistPath: r'C:\App\selected.txt',
        googleDomains: ['youtube.com', 'googlevideo.com'],
      );
      expect(compile(['api.ipify.org']), [
        '--wf-tcp=443',
        '--filter-tcp=80,443',
        r'--hostlist=C:\App\selected.txt',
        '--dpi-desync=fake',
      ]);
      expect(compile(['api.ipify.org', 'www.youtube.com']), [
        '--wf-tcp=443',
        '--filter-tcp=443',
        '--hostlist-domains=www.youtube.com',
        '--ip-id=zero',
        '--new',
        '--filter-tcp=80,443',
        r'--hostlist=C:\App\selected.txt',
        '--dpi-desync=fake',
      ]);
    },
  );

  test('Zapret inline domains cannot add an unselected Discord endpoint', () {
    const batch = '''
start "zapret" /min "%BIN%winws.exe" --wf-tcp=443 ^
--filter-tcp=443 --hostlist="%LISTS%general.txt" --dpi-desync=fake --new ^
--filter-tcp=8443 --hostlist-domains=discord.media --dpi-desync=multisplit
''';
    final args = compileZapretStrategy(
      batch,
      const ZapretPlan(['discord.com']),
      binDirectory: r'C:\Zapret\bin',
      hostlistPath: r'C:\App\selected.txt',
    );
    expect(args, contains('--hostlist=${r'C:\App\selected.txt'}'));
    expect(args.any((arg) => arg.contains('discord.media')), isFalse);
    expect(args, isNot(contains('--filter-tcp=8443')));
    expect(args, isNot(contains('--new')));
  });

  test('Zapret inline scopes intersect suffixes on label boundaries', () {
    const batch = '''
start "zapret" /min "%BIN%winws.exe" --wf-tcp=443 ^
--filter-tcp=443 --hostlist-domains=DISCORD.MEDIA,example.com,notdiscord.media,unselected.test --dpi-desync=fake
''';
    final args = compileZapretStrategy(
      batch,
      const ZapretPlan(['voice.discord.media', 'api.example.com']),
      binDirectory: r'C:\Zapret\bin',
      hostlistPath: r'C:\App\selected.txt',
    );
    expect(
      args,
      contains('--hostlist-domains=api.example.com,voice.discord.media'),
    );
    expect(
      args.any(
        (arg) =>
            arg.contains('notdiscord.media') || arg.contains('unselected.test'),
      ),
      isFalse,
    );
    final broader = compileZapretStrategy(
      batch.replaceFirst('DISCORD.MEDIA', 'VOICE.DISCORD.MEDIA'),
      const ZapretPlan(['discord.media']),
      binDirectory: r'C:\Zapret\bin',
      hostlistPath: r'C:\App\selected.txt',
    );
    expect(broader, contains('--hostlist-domains=voice.discord.media'));
  });

  test('Zapret mixed file and inline lists use only one graph hostlist', () {
    const batch = '''
start "zapret" /min "%BIN%winws.exe" --wf-tcp=443 ^
--filter-tcp=443 --hostlist-domains=outside.test --hostlist="%LISTS%general.txt" --hostlist-domains=also-outside.test --dpi-desync=fake
''';
    final args = compileZapretStrategy(
      batch,
      const ZapretPlan(['youtube.com']),
      binDirectory: r'C:\Zapret\bin',
      hostlistPath: r'C:\App\selected.txt',
    );
    expect(args.where((arg) => arg.startsWith('--hostlist=')), [
      '--hostlist=${r'C:\App\selected.txt'}',
    ]);
    expect(args.any((arg) => arg.startsWith('--hostlist-domains=')), isFalse);
    expect(args, contains('--dpi-desync=fake'));
  });

  test('Zapret inline selector syntax that cannot be scoped is rejected', () {
    for (final selector in [
      '^^discord.media',
      '*.discord.media',
      'discord..media',
      'discord.media,',
    ]) {
      final batch =
          'start "zapret" /min "%BIN%winws.exe" --wf-tcp=443 --filter-tcp=443 --hostlist-domains=$selector --dpi-desync=fake';
      expect(
        () => compileZapretStrategy(
          batch,
          const ZapretPlan(['discord.media']),
          binDirectory: r'C:\Zapret\bin',
          hostlistPath: r'C:\App\selected.txt',
        ),
        throwsFormatException,
      );
    }
  });

  test('Zapret expands a service group into its graph hostlist', () {
    final path = createPath(
      name: 'Discord',
      conditions: const [Condition(ConditionKind.serviceGroup, 'discord')],
      exit: ExitKind.direct,
      priority: 10,
      zapret: true,
    );
    final plan = ZapretPlan.fromPolicy(RoutingPolicy(paths: [path]));
    expect(
      plan!.domains,
      containsAll(['discord.com', 'discord.gg', 'discordcdn.com']),
    );
    expect(plan.domains, isNot(contains('youtube.com')));
  });

  test('Zapret plan includes only enabled domain suffix routes', () {
    final discord = createPath(
      name: 'Discord',
      conditions: [const Condition(ConditionKind.domainSuffix, 'discord.com')],
      exit: ExitKind.direct,
      priority: 10,
      zapret: true,
    );
    final youtube = createPath(
      name: 'YouTube',
      conditions: [const Condition(ConditionKind.domainSuffix, 'youtube.com')],
      exit: ExitKind.direct,
      priority: 20,
      zapret: true,
    );
    final disabled = youtube.copyWith(enabled: false);
    final plan = ZapretPlan.fromPolicy(
      RoutingPolicy(paths: [discord, disabled]),
    );
    expect(plan!.domains, ['discord.com']);
  });

  test('Zapret scope ignores paths fully shadowed by an earlier route', () {
    final direct = createPath(
      name: 'Direct Discord group',
      conditions: const [Condition(ConditionKind.serviceGroup, 'discord')],
      exit: ExitKind.direct,
      priority: 10,
    );
    final zapret = createPath(
      name: 'Zapret Discord endpoint',
      conditions: const [
        Condition(ConditionKind.domainSuffix, 'cdn.discord.com'),
      ],
      exit: ExitKind.direct,
      zapret: true,
      priority: 20,
    );
    expect(
      ZapretPlan.fromPolicy(RoutingPolicy(paths: [zapret, direct])),
      isNull,
    );
    expect(
      ZapretPlan.fromPolicy(
        RoutingPolicy(paths: [direct, zapret.copyWith(priority: 5)]),
      )!.domains,
      ['cdn.discord.com'],
    );
    expect(
      ZapretPlan.fromPolicy(
        RoutingPolicy(paths: [direct.copyWith(enabled: false), zapret]),
      )!.domains,
      ['cdn.discord.com'],
    );
  });

  test('Zapret drops only service suffixes covered by earlier paths', () {
    final direct = createPath(
      name: 'Direct Discord web',
      conditions: const [Condition(ConditionKind.domainSuffix, 'discord.com')],
      exit: ExitKind.direct,
      priority: 5,
    );
    final conditional = createPath(
      name: 'Block Discord media or subnet',
      conditions: const [
        Condition(ConditionKind.domainSuffix, 'discord.media'),
        Condition(ConditionKind.cidr, '192.0.2.0/24'),
      ],
      exit: ExitKind.block,
      priority: 10,
    );
    final zapret = createPath(
      name: 'Zapret for Discord group',
      conditions: const [
        Condition(ConditionKind.serviceGroup, 'discord'),
        Condition(ConditionKind.domainSuffix, 'extra.example'),
      ],
      exit: ExitKind.direct,
      zapret: true,
      priority: 20,
    );
    final plan = ZapretPlan.fromPolicy(
      RoutingPolicy(paths: [zapret, conditional, direct]),
    );
    expect(plan!.domains, [
      'discord.gg',
      'discordapp.com',
      'discordapp.net',
      'discordcdn.com',
      'extra.example',
    ]);
  });

  test(
    'Zapret preserves earlier host exceptions and earlier Zapret matches',
    () {
      RoutePath path(
        String host,
        ConditionKind kind,
        int position, {
        bool zapret = false,
      }) => createPath(
        name: host,
        conditions: [Condition(kind, host)],
        exit: ExitKind.direct,
        priority: position,
        zapret: zapret,
      );
      final plan = ZapretPlan.fromPolicy(
        RoutingPolicy(
          paths: [
            path(
              'keep.internal.example.com',
              ConditionKind.domain,
              0,
              zapret: true,
            ),
            path('internal.example.com', ConditionKind.domainSuffix, 10),
            path('skip.example.com', ConditionKind.domain, 20),
            path('example.com', ConditionKind.domainSuffix, 30, zapret: true),
            path('late.example.com', ConditionKind.domain, 40),
          ],
        ),
      )!;
      const batch = '''
start "zapret" /min "%BIN%winws.exe" --wf-tcp=443 ^
--filter-tcp=443 --hostlist="%LISTS%list-general.txt" --hostlist-exclude-domains=unrelated.test --dpi-desync=fake
''';
      final args = compileZapretStrategy(
        batch,
        plan,
        binDirectory: r'C:\Zapret\bin',
        hostlistPath: r'C:\App\selected.txt',
      );
      expect(args, [
        '--wf-tcp=443',
        '--filter-tcp=443',
        '--hostlist-domains=^keep.internal.example.com',
        '--dpi-desync=fake',
        '--new',
        '--filter-tcp=443',
        '--hostlist-domains=example.com',
        '--hostlist-exclude-domains=^skip.example.com,internal.example.com',
        '--dpi-desync=fake',
      ]);
    },
  );

  test('A hostless Discord filter cannot override a host exception', () {
    final exception = createPath(
      name: 'Direct exception',
      conditions: const [Condition(ConditionKind.domain, 'web.discord.com')],
      exit: ExitKind.direct,
      priority: 0,
    );
    final discord = createPath(
      name: 'Zapret Discord',
      conditions: const [Condition(ConditionKind.serviceGroup, 'discord')],
      exit: ExitKind.direct,
      priority: 10,
      zapret: true,
    );
    const batch = '''
start "zapret" /min "%BIN%winws.exe" --wf-tcp=443 --wf-udp=443 ^
--filter-tcp=443 --hostlist-domains=discord.com --dpi-desync=fake --new ^
--filter-udp=19294-19344 --filter-l7=discord,stun --dpi-desync=fake
''';
    List<String> compile(List<RoutePath> paths) => compileZapretStrategy(
      batch,
      ZapretPlan.fromPolicy(RoutingPolicy(paths: paths))!,
      binDirectory: r'C:\Zapret\bin',
      hostlistPath: r'C:\App\selected.txt',
    );
    expect(compile([discord]), contains('--filter-l7=discord,stun'));
    final args = compile([exception, discord]);
    expect(args, contains('--hostlist-exclude-domains=^web.discord.com'));
    expect(args, isNot(contains('--filter-l7=discord,stun')));
  });

  test('Zapret plan rejects selectors that cannot be isolated', () {
    final mixed = createPath(
      name: 'Mixed',
      conditions: const [
        Condition(ConditionKind.domain, 'discord.com'),
        Condition(ConditionKind.ip, '192.0.2.1'),
      ],
      exit: ExitKind.direct,
      priority: 10,
      zapret: true,
    );
    expect(
      () => ZapretPlan.fromPolicy(RoutingPolicy(paths: [mixed])),
      throwsFormatException,
    );
  });

  test('Zapret retains exact scope across specialized strategy profiles', () {
    const batch = '''
start "zapret" /min "%BIN%winws.exe" --wf-tcp=443 --wf-udp=443 ^
--filter-tcp=443 --hostlist="%LISTS%list-google.txt" --dpi-desync=fake --new ^
--filter-tcp=443 --hostlist-domains=^voice.discord.com,unrelated.test --dpi-desync=fake --new ^
--filter-udp=19294-19344 --filter-l7=discord,stun --dpi-desync=fake
''';
    List<String> compile(List<String> domains) => compileZapretStrategy(
      batch,
      ZapretPlan(domains),
      binDirectory: r'C:\Zapret\bin',
      hostlistPath: r'C:\App\selected.txt',
      googleDomains: ['google.com'],
    );
    final exact = compile([
      '^www.google.com',
      '^voice.discord.com',
      '^sub.unrelated.test.invalid',
    ]);
    expect(exact.where((arg) => arg.startsWith('--hostlist-domains=')), [
      '--hostlist-domains=^www.google.com',
      '--hostlist-domains=^voice.discord.com',
    ]);
    expect(exact, isNot(contains('--filter-l7=discord,stun')));
    final suffix = compile(['google.com', 'discord.com']);
    expect(suffix, contains('--hostlist-domains=^voice.discord.com'));
  });

  test('Zapret strategy removes broad IP sets and uses graph hostlist', () {
    const plan = ZapretPlan(['discord.com']);
    final args = compileZapretStrategy(
      strategy,
      plan,
      binDirectory: r'C:\Program Files\Zapret\bin',
      hostlistPath: r'C:\App Data\selected.txt',
    );
    expect(
      args.where((arg) => arg.startsWith('--hostlist=')),
      everyElement('--hostlist=${r'C:\App Data\selected.txt'}'),
    );
    expect(args.any((arg) => arg.startsWith('--ipset=')), isFalse);
    expect(args.any((arg) => arg.contains('%')), isFalse);
    expect(args.any((arg) => arg.contains('fake.bin')), isTrue);
    expect(args.where((arg) => arg == '--new').length, 1);
  });

  test('Zapret strategy excludes Discord-only filters for a YouTube path', () {
    const extended = '''
start "zapret" /min "%BIN%winws.exe" --wf-tcp=443 --wf-udp=443 ^
--filter-udp=443 --hostlist="%LISTS%list-general.txt" --dpi-desync=fake --new ^
--filter-udp=19294-19344 --filter-l7=discord,stun --dpi-desync=fake --new ^
--filter-tcp=443 --hostlist-domains=discord.media --dpi-desync=fake
''';
    final args = compileZapretStrategy(
      extended,
      const ZapretPlan(['youtube.com']),
      binDirectory: r'C:\Zapret\bin',
      hostlistPath: r'C:\App\selected.txt',
    );
    expect(args.any((arg) => arg.contains('discord')), isFalse);
    expect(args.any((arg) => arg == '--new'), isFalse);
  });
}
