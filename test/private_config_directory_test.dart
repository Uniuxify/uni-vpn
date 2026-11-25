import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/private_config_directory.dart';

Future<Map<String, dynamic>> _aclDetails(String path) async {
  const script = r'''
$ErrorActionPreference = 'Stop'
$entries = @((Get-Acl -LiteralPath $env:UNI_VPN_ACL_TARGET).Access)
$sids = @($entries | ForEach-Object { $_.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value })
[pscustomobject]@{
  sids = $sids
  current = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  inherited = @($entries | Where-Object { $_.IsInherited }).Count
} | ConvertTo-Json -Compress
''';
  final result = await Process.run(
    'powershell.exe',
    [
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-Command',
      script,
    ],
    environment: {
      'UNI_VPN_ACL_TARGET': path,
      'PSModulePath':
          '${Platform.environment['SystemRoot']}\\System32\\WindowsPowerShell\\v1.0\\Modules',
    },
  );
  expect(result.exitCode, 0);
  return jsonDecode(result.stdout as String) as Map<String, dynamic>;
}

void main() {
  test('Xray configuration directory removes broad access before writing secrets', () async {
    final appData = Platform.environment['APPDATA']!;
    final root = Directory(
      '$appData${Platform.pathSeparator}uni-vpn-acl-test-${DateTime.now().microsecondsSinceEpoch}',
    );
    final private = Directory('${root.path}${Platform.pathSeparator}private');
    final legacy = File(
      '${root.path}${Platform.pathSeparator}active-config.json',
    );
    await private.create(recursive: true);
    try {
      final grant = await Process.run('icacls.exe', [
        private.path,
        '/grant',
        '*S-1-1-0:(OI)(CI)R',
      ]);
      expect(grant.exitCode, 0);
      await legacy.writeAsString('old test credential');
      final file = await PrivateConfigDirectory(
        private,
        legacyFile: legacy,
      ).prepare();
      expect(await legacy.exists(), isFalse);
      await file.writeAsString('new test credential');
      // Reapplying protection to a directory already secured by an earlier launch
      // must not request audit/security privileges unavailable to ordinary users.
      await PrivateConfigDirectory(private).prepare();
      for (final path in [private.path, file.path]) {
        final acl = await _aclDetails(path);
        expect((acl['sids'] as List<dynamic>).toSet(), {
          acl['current'],
          'S-1-5-18',
          'S-1-5-32-544',
        });
      }
      final directoryAcl = await _aclDetails(private.path);
      expect(directoryAcl['inherited'], 0);
    } finally {
      final parent = await Directory(appData).resolveSymbolicLinks();
      final resolved = await root.resolveSymbolicLinks();
      if (!resolved.startsWith(
        '$parent${Platform.pathSeparator}uni-vpn-acl-test-',
      )) {
        throw StateError('Test cleanup path escaped AppData.');
      }
      await root.delete(recursive: true);
    }
  }, skip: !Platform.isWindows || Platform.environment['APPDATA'] == null);
}
