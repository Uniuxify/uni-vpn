import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/xray_executable_io.dart';
import 'package:uni_vpn_client/application/xray_installer.dart';
import 'package:uni_vpn_client/application/xray_installer_io.dart';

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

  final pinned = Directory('runtime/xray/$xrayVersion');
  test('the bundled Xray works without local installation and rejects a damaged DLL', () async {
    final bundled = await Directory('${root.path}/bundle/$xrayVersion')
        .create(recursive: true);
    for (final name in ['xray.exe', 'wintun.dll', 'geoip.dat', 'geosite.dat']) {
      await File('${pinned.path}/$name').copy('${bundled.path}/$name');
    }
    final installer = WindowsXrayInstaller(
      bundledRoot: bundled.parent,
      supportDirectory: () async => support,
    );
    expect(
      (await installer.verifiedExecutable())?.uri,
      File('${bundled.path}/xray.exe').uri,
    );
    await File('${bundled.path}/wintun.dll').writeAsString('damaged');
    expect(await installer.verifiedExecutable(), isNull);
  }, skip: !pinned.existsSync());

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
    'Xray discovery rejects incomplete and damaged installs',
    () async {
      await File('${release.path}/xray.exe').create();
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
      await expectLater(resolve(), missing);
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
