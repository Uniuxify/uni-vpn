import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/xray_installer.dart';

void main() {
  test('Xray replaces an incomplete install only after verification', () async {
    final temp = await Directory.systemTemp.createTemp('uni-vpn-xray-install-');
    addTearDown(() => temp.delete(recursive: true));
    final result = await Process.run(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-Command', _scenario],
      environment: {
        'UNI_VPN_TEST_ROOT': temp.path,
        'UNI_VPN_TEST_SCRIPT': File('scripts/install-xray.ps1').absolute.path,
        'UNI_VPN_TEST_VERSION': xrayVersion,
        'UNI_VPN_PINNED_HASH': xrayArchiveSha256,
        'PSModulePath':
            '${Platform.environment['SystemRoot']}\\System32\\WindowsPowerShell\\v1.0\\Modules',
      },
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stdout, contains('Verified repair and preserved backup'));
  }, skip: !Platform.isWindows);
}

const _scenario = r'''
$ErrorActionPreference = 'Stop'
$work = $env:UNI_VPN_TEST_ROOT
$root = Join-Path $work 'install'
$version = $env:UNI_VPN_TEST_VERSION
$destination = Join-Path $root $version
$package = Join-Path $work 'package'
$archive = Join-Path $work 'fixture.zip'
$invalidArchive = Join-Path $work 'invalid.zip'
$script = Join-Path $work 'install-xray.ps1'
$files = @('xray.exe', 'wintun.dll', 'geoip.dat', 'geosite.dat')
New-Item -ItemType Directory -Path $destination,$package -Force | Out-Null
Set-Content -LiteralPath (Join-Path $destination 'xray.exe') -Value 'incomplete install'
Set-Content -LiteralPath (Join-Path $destination '.verified-release') -Value ''
foreach ($name in $files) {
    Set-Content -LiteralPath (Join-Path $package $name) -Value 'verified fixture'
}
Compress-Archive -Path (Join-Path $package '*') -DestinationPath $archive
Set-Content -LiteralPath $invalidArchive -Value 'unverified download'
$hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
$source = Get-Content -LiteralPath $env:UNI_VPN_TEST_SCRIPT -Raw
Set-Content -LiteralPath $script -Value $source.Replace($env:UNI_VPN_PINNED_HASH, $hash) -Encoding Ascii

function Read-Executable([string]$Directory) {
    return (Get-Content -LiteralPath (Join-Path $Directory 'xray.exe') -Raw).Trim()
}
function Invoke-WebRequest($Uri, $OutFile) {
    if ((Read-Executable $destination) -ne 'incomplete install') {
        throw 'The original install changed before its replacement was verified.'
    }
    Copy-Item -LiteralPath $fixtureArchive -Destination $OutFile
}

$fixtureArchive = $invalidArchive
$failed = $false
try {
    & $script -DestinationRoot $root
} catch {
    if ($_.Exception.Message -ne 'Xray archive checksum mismatch.') { throw }
    $failed = $true
}
if (!$failed -or (Read-Executable $destination) -ne 'incomplete install') {
    throw 'A failed verification must preserve the original install.'
}
if (@(Get-ChildItem -LiteralPath $root -Force).Count -ne 1) { throw 'Failed verification left staging files.' }

$fixtureArchive = $archive
& $script -DestinationRoot $root
if ((Read-Executable $destination) -ne 'verified fixture') { throw 'Verified version was not published.' }
if ((Get-Content -LiteralPath (Join-Path $destination '.verified-release') -Raw).Trim() -ne "$version $hash") {
    throw 'Expected verification marker was not published.'
}
$backups = @(Get-ChildItem -LiteralPath $root -Filter '*.incomplete' -Directory -Force)
if ($backups.Count -ne 1 -or (Read-Executable $backups[0].FullName) -ne 'incomplete install') {
    throw 'The original incomplete install was not preserved.'
}
& $script -DestinationRoot $root
if (@(Get-ChildItem -LiteralPath $root -Force).Count -ne 2) { throw 'Unexpected files after verified reinstall.' }
Write-Output 'Verified repair and preserved backup'
''';
