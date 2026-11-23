import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/zapret_plan.dart';

void main() {
  final root = Directory('runtime/zapret/1.10.4/zapret-discord-youtube-1.10.4');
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
    }
  }, skip: !root.existsSync());
}
