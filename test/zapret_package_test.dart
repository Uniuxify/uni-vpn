import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/zapret_plan.dart';
import 'package:uni_vpn_client/domain/service_groups.dart';

void main() {
  final root = Directory('runtime/zapret/1.10.4/zapret-discord-youtube-1.10.4');
  final winws = File('${root.path}/bin/winws.exe').absolute;

  test(
    'Pinned Winws accepts compiled exact hostname exclusions',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'uni-vpn-zapret-scope-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final plan = ZapretPlan.fromPolicy(
        RoutingPolicy(
          paths: [
            createPath(
              name: 'Direct exception',
              conditions: const [
                Condition(ConditionKind.domain, 'excluded.example.com'),
              ],
              exit: ExitKind.direct,
              priority: 0,
            ),
            createPath(
              name: 'Zapret suffix',
              conditions: const [
                Condition(ConditionKind.domainSuffix, 'example.com'),
              ],
              exit: ExitKind.direct,
              priority: 10,
              zapret: true,
            ),
          ],
        ),
      )!;
      const strategy = '''
start "zapret" /min "%BIN%winws.exe" --wf-tcp=443 ^
--filter-tcp=443 --hostlist="%LISTS%list-general.txt" --dpi-desync=fake
''';
      final log = File('${temp.path}/validation.log');
      final arguments = compileZapretStrategy(
        strategy,
        plan,
        binDirectory: winws.parent.path,
        hostlistPath: '${temp.path}/unused.txt',
      );
      final result = await Process.run(winws.path, [
        '--dry-run',
        '--debug=@${log.path}',
        ...arguments,
      ], workingDirectory: winws.parent.path);
      expect(result.exitCode, 0);
      final report = await log.readAsString();
      expect(report, contains('exclude fixed hostlist'));
      expect(report, contains('command line parameters verified'));
    },
    skip:
        !Platform.isWindows ||
        !winws.existsSync() ||
        Platform.environment['UNI_VPN_LIVE_ZAPRET_DRY_RUN'] != '1',
  );

  test('all pinned Zapret strategies compile to scoped arguments', () async {
    final strategies = await root
        .list()
        .where(
          (entry) =>
              entry is File &&
              RegExp(
                r'^general.*\.bat$',
                caseSensitive: false,
              ).hasMatch(entry.uri.pathSegments.last),
        )
        .cast<File>()
        .toList();
    expect(strategies.length, greaterThan(10));
    var strategiesWithMedia = 0;
    for (final strategy in strategies) {
      late final List<String> args;
      try {
        args = compileZapretStrategy(
          await strategy.readAsString(),
          const ZapretPlan(['discord.com']),
          binDirectory: r'C:\Zapret\bin',
          hostlistPath: r'C:\App\selected.txt',
        );
      } on FormatException catch (error) {
        fail('${strategy.uri.pathSegments.last}: ${error.message}');
      }
      expect(
        args.any(
          (arg) => arg.startsWith('--hostlist=${r'C:\App\selected.txt'}'),
        ),
        isTrue,
        reason: strategy.uri.pathSegments.last,
      );
      expect(
        args.any((arg) => arg.startsWith('--ipset=')),
        isFalse,
        reason: strategy.uri.pathSegments.last,
      );
      expect(
        args.any((arg) => arg.contains('%')),
        isFalse,
        reason: strategy.uri.pathSegments.last,
      );
      expect(
        args.any((arg) => arg.startsWith('--hostlist-domains=')),
        isFalse,
        reason:
            'The discord.com-only plan must not add the separate discord.media suffix: ${strategy.uri.pathSegments.last}',
      );
      final original = await strategy.readAsString();
      if (original.contains('--hostlist-domains=discord.media')) {
        strategiesWithMedia++;
        final serviceArgs = compileZapretStrategy(
          original,
          ZapretPlan(serviceGroupById('discord')!.domainSuffixes),
          binDirectory: r'C:\Zapret\bin',
          hostlistPath: r'C:\App\selected.txt',
        );
        expect(
          serviceArgs,
          contains('--hostlist-domains=discord.media'),
          reason:
              'The complete Discord service group must retain its selected media filter: ${strategy.uri.pathSegments.last}',
        );
      }
    }
    expect(strategiesWithMedia, greaterThan(10));
  }, skip: !root.existsSync());
}
