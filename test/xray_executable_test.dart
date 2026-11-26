import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/xray_executable_io.dart';
import 'package:uni_vpn_client/application/xray_installer.dart';

void main() {
  late Directory root;
  late Directory support;
  late Directory release;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('uni-vpn-xray-lookup-');
    addTearDown(() => root.delete(recursive: true));
    support = Directory('${root.path}/support');
    release = await Directory('${support.path}/xray/$xrayVersion')
        .create(recursive: true);
  });

  Future<File> resolve({String? configured}) => findXrayExecutable(
    supportDirectory: () async => support,
    environment: {'UNI_VPN_XRAY_PATH': ?configured},
  );

  final missing = throwsA(
    isA<StateError>().having(
      (error) => error.message,
      'message',
      contains('Install the verified core in Settings'),
    ),
  );

  test(
    'Corrupt verification metadata is treated as an incomplete install',
    () async {
      final marker = File('${release.path}/.verified-release');
      await marker.writeAsBytes([0xff, 0xd8]);
      await expectLater(resolve(), missing);
    },
  );

  test(
    'Xray discovery ignores a runtime tree in the working directory',
    () async {
      final unrelated = await Directory(
        '${root.path}/launch/runtime/xray/$xrayVersion',
      ).create(recursive: true);
      await File('${unrelated.path}/xray.exe').create();
      await IOOverrides.runZoned(
        () => expectLater(resolve(), missing),
        getCurrentDirectory: () => Directory('${root.path}/launch'),
      );
    },
  );

  test(
    'Xray discovery requires the pinned marker, binary and geodata',
    () async {
      final executable = await File('${release.path}/xray.exe').create();
      final marker = File('${release.path}/.verified-release');
      await marker.writeAsString('$xrayVersion wrong');
      await File('${release.path}/geoip.dat').create();
      final geosite = await File('${release.path}/geosite.dat').create();
      final wintun = File('${release.path}/wintun.dll');
      await wintun.create();
      await expectLater(resolve(), missing);
      await geosite.delete();
      await marker.writeAsString('$xrayVersion $xrayArchiveSha256');
      await expectLater(resolve(), missing);
      await geosite.create();
      await wintun.delete();
      await expectLater(resolve(), missing);
      await wintun.create();

      expect((await resolve()).uri, executable.uri);
      final selected = await selectXrayCore(
        supportDirectory: () async => support,
        environment: const {},
      );
      expect(selected.comparison, isFalse);
    },
  );

  test(
    'Xray discovery accepts an explicit existing absolute override',
    () async {
      final override = await File('${root.path}/comparison-xray.exe').create();
      expect((await resolve(configured: override.path)).uri, override.uri);
    },
  );

  test('Xray discovery rejects a relative or missing override', () async {
    final invalid = throwsA(
      isA<StateError>().having(
        (error) => error.message,
        'message',
        contains('UNI_VPN_XRAY_PATH must name an existing absolute file'),
      ),
    );
    final existing = File('pubspec.yaml');
    expect(await existing.exists(), isTrue);
    await expectLater(resolve(configured: existing.path), invalid);
    await expectLater(
      resolve(configured: '${root.path}/missing-xray.exe'),
      invalid,
    );
  });
}
