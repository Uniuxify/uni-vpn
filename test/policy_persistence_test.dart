import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/repository_io.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/routing_profiles.dart';

void main() {
  test(
    'A failed catalog write preserves every graph and the selected profile',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'uni-vpn-profile-catalog-',
      );
      addTearDown(() => root.delete(recursive: true));
      WindowsRepository repository() =>
          WindowsRepository(supportDirectory: () async => root);
      final first = NamedRoutingProfile(
        id: 'first',
        name: 'First',
        policy: const RoutingPolicy(defaultExit: ExitKind.block),
      );
      final before = RoutingProfiles(
        activeId: first.id,
        profiles: [first],
      ).add('Second');
      await repository().saveRoutingProfiles(before);
      final file = File('${root.path}/routing-profiles.json');
      final contents = await file.readAsString();
      await Directory('${file.path}.tmp').create();
      await expectLater(
        repository().saveRoutingProfiles(before.select(first.id)),
        throwsA(isA<FileSystemException>()),
      );
      expect(await file.readAsString(), contents);
      expect(
        (await repository().loadRoutingProfiles())!.toJson(),
        before.toJson(),
      );
      expect(() => before.add(' first '), throwsFormatException);
    },
  );
  test('Real policy files preserve layout and routing across restart and failed writes', () async {
    final root = await Directory.systemTemp.createTemp('uni-vpn-policy-');
    addTearDown(() => root.delete(recursive: true));
    WindowsRepository repository() =>
        WindowsRepository(supportDirectory: () async => root);
    final path = createPath(
      name: 'Example',
      conditions: [const Condition(ConditionKind.domain, 'example.com')],
      exit: ExitKind.block,
      priority: 3,
    );
    final policy = RoutingPolicy(paths: [path])
        .withNodePosition('pc', const NodePosition(123, 234));
    expect((await repository().loadPolicy()).paths, isEmpty);
    await repository().savePolicy(policy);
    final file = File('${root.path}/policy.json');
    final original = await file.readAsString();
    expect(jsonDecode(original), policy.toJson());
    final loaded = await repository().loadPolicy();
    expect(loaded.toJson(), policy.toJson());
    await expectLater(
      repository().savePolicy(
        policy.copyWith(paths: [path.copyWith(priority: -1)]),
      ),
      throwsFormatException,
    );
    expect(await file.readAsString(), original);
    final obstruction = await Directory('${file.path}.tmp').create();
    await expectLater(
      repository().savePolicy(policy.withDefaultExit(ExitKind.block)),
      throwsA(isA<FileSystemException>()),
    );
    expect(await file.readAsString(), original);
    await obstruction.delete();
    await repository().savePolicy(policy.withDefaultExit(ExitKind.block));
    expect((await repository().loadPolicy()).defaultExit, ExitKind.block);
    expect(await File('${file.path}.tmp').exists(), isFalse);
    await file.writeAsString('{invalid json');
    await expectLater(repository().loadPolicy(), throwsFormatException);
  });
}
