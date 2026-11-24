import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/zapret_plan.dart';

const strategy = '''
@echo off
start "zapret: general" /min "%BIN%winws.exe" --wf-tcp=80,443,%GameFilterTCP% --wf-udp=443,%GameFilterUDP% ^
--filter-udp=443 --hostlist="%LISTS%list-general.txt" --dpi-desync=fake --new ^
--filter-tcp=443 --hostlist="%LISTS%list-google.txt" --hostlist-exclude="%LISTS%list-exclude.txt" --dpi-desync=multisplit --dpi-desync-split-seqovl-pattern="%BIN%fake.bin" --new ^
--filter-tcp=443 --hostlist="%LISTS%list-general.txt" --ipset="%LISTS%ipset-all.txt" --dpi-desync=fake --new ^
--filter-tcp=%GameFilterTCP% --ipset="%LISTS%ipset-all.txt" --dpi-desync=fake
''';

void main() {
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

  test('Zapret plan rejects selectors that cannot be isolated', () {
    final exact = createPath(
      name: 'Exact',
      conditions: [const Condition(ConditionKind.domain, 'discord.com')],
      exit: ExitKind.direct,
      priority: 10,
      zapret: true,
    );
    expect(
      () => ZapretPlan.fromPolicy(RoutingPolicy(paths: [exact])),
      throwsFormatException,
    );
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
