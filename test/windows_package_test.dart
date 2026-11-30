import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

Future<ProcessResult> _powershell(
  List<String> arguments, {
  Map<String, String> environment = const {},
}) => Process.run(
  'powershell.exe',
  arguments,
  environment: {
    'PSModulePath':
        '${Platform.environment['SystemRoot']}\\System32\\WindowsPowerShell\\v1.0\\Modules',
    ...environment,
  },
);

void main() {
  test('Portable archive includes runner and notices with verified hashes, excluding unrelated files', () async {
    final root = await Directory.systemTemp.createTemp('uni-vpn-package-');
    addTearDown(() => root.delete(recursive: true));
    final source = Directory('${root.path}/runner');
    final output = Directory('${root.path}/output');
    final files = {
      'uni_vpn_client.exe': 'runner',
      'flutter_windows.dll': 'engine',
      'flutter_secure_storage_windows_plugin.dll': 'plugin',
      'data/app.so': 'compiled application',
      'data/icudtl.dat': 'icu',
      'data/flutter_assets/AssetManifest.bin': 'assets',
      'data/flutter_assets/NOTICES.Z': 'notices',
      'data/flutter_assets/assets/images/connect-off.png': 'off image',
      'data/flutter_assets/assets/images/connect-on.png': 'on image',
      'data/flutter_assets/scripts/install-xray.ps1': 'Xray installer',
      'data/flutter_assets/scripts/install-zapret.ps1': 'Zapret installer',
      'native_assets.json': '{}',
      'subscription-url.txt': 'local-test-fixture-not-a-secret',
      'secrets/private.txt': 'excluded',
    };
    for (final entry in files.entries) {
      final file = File('${source.path}/${entry.key}');
      await file.parent.create(recursive: true);
      await file.writeAsString(entry.value);
    }
    final fixture = await Directory('${root.path}/packager/scripts').create(recursive: true);
    final fixtureRoot = fixture.parent.path;
    await Directory('$fixtureRoot/docs').create();
    for (final file in ['LICENSE', 'pubspec.yaml', 'docs/PORTABLE_WINDOWS.md',
      'scripts/package-windows.ps1', 'scripts/verify-windows-package.ps1']) {
      await File(file).copy('$fixtureRoot/$file');
    }
    const xrayVersion = 'v26.10.31';
    final xray = await Directory('$fixtureRoot/runtime/xray/$xrayVersion').create(recursive: true);
    final hashes = <String, String>{};
    for (final name in ['xray.exe', 'wintun.dll', 'geoip.dat', 'geosite.dat', 'LICENSE', 'LICENSE-Wintun']) {
      final bytes = utf8.encode('fixture $name');
      await File('${xray.path}/$name').writeAsBytes(bytes);
      hashes[name] = sha256.convert(bytes).toString();
    }
    await File('${fixture.path}/xray-package.json').writeAsString(jsonEncode({
      'version': xrayVersion, 'files': hashes,
    }));
    final script = '${fixture.path}/package-windows.ps1';
    Future<ProcessResult> packageRunner({bool inPlace = false}) => _powershell([
      '-NoProfile',
      '-NonInteractive',
      '-File',
      script,
      '-BuildDirectory',
      source.path,
      if (!inPlace) ...['-OutputDirectory', output.path],
    ]);
    for (final required in [
      'data/app.so',
      'flutter_secure_storage_windows_plugin.dll',
      'data/flutter_assets/scripts/install-zapret.ps1',
    ]) {
      final file = File('${source.path}/$required');
      await file.delete();
      final incomplete = await packageRunner();
      expect(incomplete.exitCode, isNot(0));
      expect(incomplete.stderr, contains('Missing runner file: $required'));
      expect(await output.exists(), isFalse);
      await file.writeAsString(files[required]!);
    }
    final core = File('${xray.path}/xray.exe');
    await core.writeAsString('damaged');
    final damaged = await packageRunner();
    expect(damaged.exitCode, isNot(0));
    expect(damaged.stderr, contains('Xray package file does not match the pin: xray.exe'));
    await core.writeAsString('fixture xray.exe');
    final result = await packageRunner();
    expect(result.exitCode, 0, reason: '${result.stdout} ${result.stderr}');
    for (final entry in hashes.entries) {
      final file = File('${source.path}/xray/$xrayVersion/${entry.key}');
      expect(await file.exists(), isTrue, reason: 'Runner is missing ${entry.key}.');
      expect(sha256.convert(await file.readAsBytes()).toString(), entry.value);
    }
    final archive = (await output.list().toList())
        .whereType<File>()
        .singleWhere((f) => f.path.endsWith('.zip'));
    final extracted = '${root.path}/extracted';
    final inspect = await _powershell(
      [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r'Expand-Archive -LiteralPath $env:PACKAGE_ARCHIVE -DestinationPath $env:PACKAGE_EXTRACTED; (Get-FileHash -LiteralPath $env:PACKAGE_ARCHIVE -Algorithm SHA256).Hash',
      ],
      environment: {
        'PACKAGE_ARCHIVE': archive.path,
        'PACKAGE_EXTRACTED': extracted,
      },
    );
    expect(inspect.exitCode, 0, reason: '${inspect.stderr}');
    expect(
      (await File('${archive.path}.sha256').readAsString()).split(' ').first,
      inspect.stdout.toString().trim().toLowerCase(),
    );
    final package = (await Directory(
      extracted,
    ).list().toList()).whereType<Directory>().single;
    final manifest = jsonDecode(
      await File('${package.path}/manifest.json').readAsString(),
    ) as Map<String, dynamic>;
    final entries = (manifest['files'] as List).cast<Map<String, dynamic>>();
    final names = entries.map((e) => e['path']).toSet();
    expect(
      names,
      containsAll([
        'uni_vpn_client.exe',
        'flutter_windows.dll',
        'flutter_secure_storage_windows_plugin.dll',
        'data/app.so',
        'data/flutter_assets/scripts/install-xray.ps1',
        'data/flutter_assets/scripts/install-zapret.ps1',
        'native_assets.json',
        'data/flutter_assets/NOTICES.Z',
        'README.md',
        'LICENSE',
        for (final name in hashes.keys) 'xray/$xrayVersion/$name',
      ]),
    );
    expect(names, isNot(contains('subscription-url.txt')));
    expect(
      await File('${package.path}/LICENSE').readAsBytes(),
      await File('LICENSE').readAsBytes(),
    );
    expect(await Directory('${package.path}/secrets').exists(), isFalse);
    for (final entry in entries) {
      final file = File('${package.path}/${entry['path']}');
      expect(await file.length(), entry['bytes']);
      final hash = await _powershell(
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'(Get-FileHash -LiteralPath $env:PACKAGE_FILE -Algorithm SHA256).Hash',
        ],
        environment: {'PACKAGE_FILE': file.path},
      );
      expect(hash.exitCode, 0);
      expect(entry['sha256'], hash.stdout.toString().trim().toLowerCase());
    }
    Future<ProcessResult> verifyArchive() => _powershell([
      '-NoProfile',
      '-NonInteractive',
      '-File',
      '${fixture.path}/verify-windows-package.ps1',
      '-ArchivePath',
      archive.path,
    ]);
    final verified = await verifyArchive();
    expect(verified.exitCode, 0, reason: '${verified.stderr}');
    expect(verified.stdout, contains('${entries.length} packaged files'));

    final sidecar = File('${archive.path}.sha256');
    final originalSidecar = await sidecar.readAsString();
    await sidecar.writeAsString(
      originalSidecar.replaceFirst(RegExp(r'^[a-f0-9]{64}'), '0' * 64),
    );
    final wrongArchiveHash = await verifyArchive();
    expect(wrongArchiveHash.exitCode, isNot(0));
    expect(
      wrongArchiveHash.stderr,
      contains('Windows archive checksum mismatch'),
    );
    await sidecar.writeAsString(originalSidecar);

    Future<void> alterArchive(String path, String? contents) async {
      final edit = await _powershell(
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'''
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$item = Get-Item -LiteralPath $env:PACKAGE_ARCHIVE
$zip = [IO.Compression.ZipFile]::Open($item.FullName, 'Update')
try {
    $root = [IO.Path]::GetFileNameWithoutExtension($item.Name)
    $name = "$root\$env:PACKAGE_ENTRY"
    $existing = $zip.Entries | Where-Object { $_.FullName.Replace('\', '/') -ceq $name.Replace('\', '/') } | Select-Object -First 1
    if ($null -ne $existing) { $existing.Delete() }
    if ($env:PACKAGE_REMOVE_ENTRY -ne '1') {
        $writer = [IO.StreamWriter]::new($zip.CreateEntry($name).Open())
        try { $writer.Write($env:PACKAGE_CONTENTS) } finally { $writer.Dispose() }
    }
} finally { $zip.Dispose() }
$hash = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText("$($item.FullName).sha256", "$hash  $($item.Name)")
''',
        ],
        environment: {
          'PACKAGE_ARCHIVE': archive.path,
          'PACKAGE_ENTRY': path,
          'PACKAGE_REMOVE_ENTRY': contents == null ? '1' : '0',
          'PACKAGE_CONTENTS': ?contents,
        },
      );
      expect(edit.exitCode, 0, reason: '${edit.stderr}');
    }

    final originalArchive = await archive.readAsBytes();
    const bundledCorePath = 'xray/$xrayVersion/xray.exe';
    const changedCore = 'substituted xray';
    await alterArchive(bundledCorePath, changedCore);
    await alterArchive(
      'manifest.json',
      jsonEncode({
        ...manifest,
        'files': [
          for (final entry in entries)
            if (entry['path'] == bundledCorePath)
              {
                ...entry,
                'bytes': changedCore.length,
                'sha256': sha256.convert(utf8.encode(changedCore)).toString(),
              }
            else
              entry,
        ],
      }),
    );
    final changedPin = await verifyArchive();
    expect(changedPin.exitCode, isNot(0));
    expect(changedPin.stderr, contains('Xray package file does not match the pin: $bundledCorePath'));

    await archive.writeAsBytes(originalArchive);
    await alterArchive('LICENSE', null);
    await alterArchive(
      'manifest.json',
      jsonEncode({
        ...manifest,
        'files': entries.where((entry) => entry['path'] != 'LICENSE').toList(),
      }),
    );
    final missingLicense = await verifyArchive();
    expect(missingLicense.exitCode, isNot(0));
    expect(
      missingLicense.stderr,
      contains('Missing Windows package file: LICENSE'),
    );

    await archive.writeAsBytes(originalArchive);
    await alterArchive('uni_vpn_client.exe', 'RUNNER');
    final changedBinary = await verifyArchive();
    expect(changedBinary.exitCode, isNot(0));
    expect(
      changedBinary.stderr,
      contains('Windows package file checksum mismatch: uni_vpn_client.exe'),
    );
    await archive.writeAsBytes(originalArchive);
    await alterArchive('extra.dll', 'unlisted');
    final extraFile = await verifyArchive();
    expect(extraFile.exitCode, isNot(0));
    expect(extraFile.stderr, contains('files missing from its manifest'));

    final repeated = await packageRunner();
    expect(repeated.exitCode, isNot(0));

    final inPlace = await packageRunner(inPlace: true);
    expect(inPlace.exitCode, 0, reason: '${inPlace.stderr}');
    final releases = Directory('$fixtureRoot/releases');
    final current = Directory('${releases.path}/current');
    final archiveName = archive.uri.pathSegments.last;
    final packageName = archiveName.replaceFirst(RegExp(r'\.zip$'), '');
    final currentRunner = File('${current.path}/$packageName/uni_vpn_client.exe');
    final currentZip = File('${current.path}/$archiveName');
    expect(await currentRunner.readAsString(), files['uni_vpn_client.exe']);
    final firstZip = await currentZip.readAsBytes();
    final currentChecksum = File('${currentZip.path}.sha256');
    final firstChecksum = await currentChecksum.readAsBytes();

    const nextRunner = 'next Windows build';
    await File('${source.path}/uni_vpn_client.exe').writeAsString(nextRunner);
    await currentChecksum.writeAsString('invalid checksum');
    final badHistory = await packageRunner(inPlace: true);
    expect(badHistory.exitCode, isNot(0));
    expect(
      badHistory.stderr,
      contains('Previous release archive checksum mismatch.'),
    );
    expect(await currentRunner.readAsString(), files['uni_vpn_client.exe']);
    expect(await currentZip.readAsBytes(), firstZip);
    await currentChecksum.writeAsBytes(firstChecksum);

    final next = await packageRunner(inPlace: true);
    expect(next.exitCode, 0, reason: '${next.stderr}');
    expect(await currentRunner.readAsString(), nextRunner);
    final currentEntries = await current
        .list()
        .map((entry) => entry.path.substring(current.path.length + 1))
        .toList();
    expect(
      currentEntries,
      unorderedEquals([packageName, archiveName, '$archiveName.sha256']),
    );

    final history = Directory('${releases.path}/history');
    final archived = await history
        .list(recursive: true)
        .where((entry) => entry is File && entry.path.endsWith('.zip'))
        .cast<File>()
        .single;
    expect(await archived.readAsBytes(), firstZip);
    expect(await File('${archived.path}.sha256').readAsBytes(), firstChecksum);

    final verifiedCurrent = await _powershell([
      '-NoProfile',
      '-NonInteractive',
      '-File',
      '${fixture.path}/verify-windows-package.ps1',
      '-ArchivePath',
      currentZip.path,
    ]);
    expect(verifiedCurrent.exitCode, 0, reason: '${verifiedCurrent.stderr}');
    final latestExtraction = '${root.path}/latest';
    final extractCurrent = await _powershell(
      [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r'Expand-Archive -LiteralPath $env:PACKAGE_ARCHIVE -DestinationPath $env:PACKAGE_EXTRACTED',
      ],
      environment: {
        'PACKAGE_ARCHIVE': currentZip.path,
        'PACKAGE_EXTRACTED': latestExtraction,
      },
    );
    expect(extractCurrent.exitCode, 0, reason: '${extractCurrent.stderr}');
    final latestFolder = await Directory(latestExtraction).list().single;
    expect(
      await File('${latestFolder.path}/uni_vpn_client.exe').readAsString(),
      nextRunner,
    );
  }, skip: !Platform.isWindows ? 'Windows packaging contract.' : false);
}
