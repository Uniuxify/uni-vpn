import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Zapret publishes a complete version only after a successful retry', () async {
    final temp = await Directory.systemTemp.createTemp(
      'uni-vpn-zapret-install-',
    );
    addTearDown(() => temp.delete(recursive: true));
    final result = await Process.run(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-Command', _scenario],
      environment: {
        'UNI_VPN_ZAPRET_TEST_ROOT': temp.path,
        'UNI_VPN_ZAPRET_TEST_SCRIPT': File('scripts/install-zapret.ps1')
            .absolute
            .path,
        'PSModulePath':
            '${Platform.environment['SystemRoot']}\\System32\\WindowsPowerShell\\v1.0\\Modules',
      },
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stdout, contains('Recovered and verified'));
  }, skip: !Platform.isWindows);
}

const _scenario = r'''
$ErrorActionPreference = 'Stop'
$work = $env:UNI_VPN_ZAPRET_TEST_ROOT
$root = Join-Path $work 'install'
$previous = Join-Path $root '1.10.3'
$destination = Join-Path $root '1.10.4'
$archive = Join-Path $work 'fixture.zip'
$invalidArchive = Join-Path $work 'invalid.zip'
$package = Join-Path $work 'zapret-discord-youtube-1.10.4'
$bin = Join-Path $package 'bin'
New-Item -ItemType Directory -Path $previous,$bin -Force | Out-Null
Set-Content -LiteralPath (Join-Path $previous '.verified-release') -Value 'previous'
foreach ($name in @('winws.exe', 'WinDivert.dll', 'WinDivert64.sys')) {
    Set-Content -LiteralPath (Join-Path $bin $name) -Value 'synthetic fixture'
}
Set-Content -LiteralPath (Join-Path $package 'general.bat') -Value 'synthetic fixture'
Compress-Archive -LiteralPath $package -DestinationPath $archive
$fixtureArchive = $invalidArchive
$expectIncomplete = $false
Set-Content -LiteralPath $invalidArchive -Value 'This file is not a ZIP archive.'
function Invoke-WebRequest($Uri, $OutFile) {
    if ($expectIncomplete) {
        $payload = Get-Content -LiteralPath (Join-Path $destination 'preserve.txt') -Raw
        if ($payload.Trim() -ne 'incomplete version') { throw 'The incomplete version changed before verification.' }
    }
    elseif (Test-Path -LiteralPath $destination) { throw 'The final version appeared before download.' }
    Copy-Item -LiteralPath $fixtureArchive -Destination $OutFile
}
$hash = (Get-FileHash -LiteralPath $invalidArchive -Algorithm SHA256).Hash
$failed = $false
try {
    & $env:UNI_VPN_ZAPRET_TEST_SCRIPT -Version '1.10.4' -Sha256 $hash -DestinationRoot $root
} catch {
    if ($_.Exception.GetBaseException() -isnot [System.IO.InvalidDataException]) { throw }
    $failed = $true
}
if (!$failed -or (Test-Path -LiteralPath $destination)) { throw 'Failed extraction published a version.' }
if (@(Get-ChildItem -LiteralPath $root -Force).Count -ne 1) { throw 'Failed extraction left staging files.' }

$fixtureArchive = $archive
$hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash
$failed = $false
try {
    & $env:UNI_VPN_ZAPRET_TEST_SCRIPT -Version '1.10.4' -Sha256 $hash -DestinationRoot $root
} catch {
    if ($_.Exception.Message -ne 'The verified Zapret archive is missing required files.') { throw }
    $failed = $true
}
if (!$failed -or (Test-Path -LiteralPath $destination)) { throw 'Missing Google hostlist published a version.' }
if (@(Get-ChildItem -LiteralPath $root -Force).Count -ne 1) { throw 'Incomplete archive left staging files.' }
$lists = Join-Path $package 'lists'
New-Item -ItemType Directory -Path $lists | Out-Null
Set-Content -LiteralPath (Join-Path $lists 'list-google.txt') -Value 'youtube.com'
Compress-Archive -LiteralPath $package -DestinationPath $archive -Force
$hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash

# Abrupt termination can leave a staging directory. It must not block retry.
$orphan = Join-Path $root '.zapret-1.10.4-test-orphan.staging'
New-Item -ItemType Directory -Path $orphan | Out-Null
& $env:UNI_VPN_ZAPRET_TEST_SCRIPT -Version '1.10.4' -Sha256 $hash -DestinationRoot $root
if ((Get-Content -LiteralPath (Join-Path $destination '.verified-release') -Raw).Trim() -ne "1.10.4 $($hash.ToLowerInvariant())") {
    throw 'Expected verification marker was not published.'
}
if ((Get-Content -LiteralPath (Join-Path $destination 'zapret-discord-youtube-1.10.4/bin/winws.exe') -Raw).Trim() -ne 'synthetic fixture') {
    throw 'The installed binary did not come from the fixture.'
}
if ((Get-Content -LiteralPath (Join-Path $previous '.verified-release') -Raw).Trim() -ne 'previous') { throw 'Previous release changed.' }
if (@(Get-ChildItem -LiteralPath $root -Force).Count -ne 3) { throw 'Unexpected files after retry.' }

$hostlist = Join-Path $destination 'zapret-discord-youtube-1.10.4/lists/list-google.txt'
Remove-Item -LiteralPath $hostlist
Set-Content -LiteralPath (Join-Path $destination 'preserve.txt') -Value 'incomplete version'
$expectIncomplete = $true
$fixtureArchive = $invalidArchive
$failed = $false
try {
    & $env:UNI_VPN_ZAPRET_TEST_SCRIPT -Version '1.10.4' -Sha256 $hash -DestinationRoot $root
} catch {
    if ($_.Exception.Message -notlike 'Zapret archive checksum mismatch.*') { throw }
    $failed = $true
}
if (!$failed -or !(Test-Path -LiteralPath (Join-Path $destination 'preserve.txt'))) {
    throw 'Failed repair did not preserve the incomplete version.'
}
if (@(Get-ChildItem -LiteralPath $root -Force).Count -ne 3) { throw 'Failed repair left staging files.' }

$fixtureArchive = $archive
& $env:UNI_VPN_ZAPRET_TEST_SCRIPT -Version '1.10.4' -Sha256 $hash -DestinationRoot $root
if ((Get-Content -LiteralPath $hostlist -Raw).Trim() -ne 'youtube.com') { throw 'The repaired version is incomplete.' }
$backups = @(Get-ChildItem -LiteralPath $root -Filter '*.incomplete' -Directory -Force)
if ($backups.Count -ne 1 -or (Get-Content -LiteralPath (Join-Path $backups[0].FullName 'preserve.txt') -Raw).Trim() -ne 'incomplete version') {
    throw 'The incomplete version was not preserved as a backup.'
}
if ((Get-Content -LiteralPath (Join-Path $previous '.verified-release') -Raw).Trim() -ne 'previous') { throw 'Previous release changed during repair.' }
& $env:UNI_VPN_ZAPRET_TEST_SCRIPT -Version '1.10.4' -Sha256 $hash -DestinationRoot $root
if (@(Get-ChildItem -LiteralPath $root -Force).Count -ne 4) { throw 'Unexpected files after verified reinstall.' }
Write-Output 'Recovered and verified'
''';
