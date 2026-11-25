import 'dart:convert';
import 'dart:io';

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
    final script = File('scripts/package-windows.ps1').absolute.path;
    Future<ProcessResult> packageRunner() => _powershell([
      '-NoProfile',
      '-NonInteractive',
      '-File',
      script,
      '-BuildDirectory',
      source.path,
      '-OutputDirectory',
      output.path,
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
    final result = await packageRunner();
    expect(result.exitCode, 0, reason: '${result.stdout} ${result.stderr}');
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
      ]),
    );
    expect(names, isNot(contains('subscription-url.txt')));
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
    final repeated = await packageRunner();
    expect(repeated.exitCode, isNot(0));
  }, skip: !Platform.isWindows ? 'Windows packaging contract.' : false);
}
