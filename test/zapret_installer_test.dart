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
$package = Join-Path $work 'zapret-discord-youtube-1.10.4'
$bin = Join-Path $package 'bin'
New-Item -ItemType Directory -Path $previous,$bin -Force | Out-Null
Set-Content -LiteralPath (Join-Path $previous '.verified-release') -Value 'previous'
foreach ($name in @('winws.exe', 'WinDivert.dll', 'WinDivert64.sys')) {
    Set-Content -LiteralPath (Join-Path $bin $name) -Value 'synthetic fixture'
}
Set-Content -LiteralPath (Join-Path $package 'general.bat') -Value 'synthetic fixture'
Compress-Archive -LiteralPath $package -DestinationPath $archive
$global:zapretFixtureArchive = $archive
$global:zapretInterrupt = $true
$global:zapretPublishedDuringExtraction = $false
function Invoke-WebRequest($Uri, $OutFile) {
    Copy-Item -LiteralPath $global:zapretFixtureArchive -Destination $OutFile
}
function Expand-Archive($LiteralPath, $DestinationPath) {
    if (Test-Path -LiteralPath $destination) { $global:zapretPublishedDuringExtraction = $true }
    if ($global:zapretInterrupt) {
        Set-Content -LiteralPath (Join-Path $DestinationPath 'partial.txt') -Value 'partial'
        throw 'Simulated interrupted extraction'
    }
    Microsoft.PowerShell.Archive\Expand-Archive -LiteralPath $LiteralPath -DestinationPath $DestinationPath
}
$hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash
$failed = $false
try {
    & $env:UNI_VPN_ZAPRET_TEST_SCRIPT -Version '1.10.4' -Sha256 $hash -DestinationRoot $root
} catch {
    if ($_.Exception.Message -ne 'Simulated interrupted extraction') { throw }
    $failed = $true
}
if (!$failed -or (Test-Path -LiteralPath $destination)) { throw 'Failed extraction published a version.' }
if (@(Get-ChildItem -LiteralPath $root -Force).Count -ne 1) { throw 'Failed extraction left staging files.' }

$global:zapretInterrupt = $false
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
if ($global:zapretPublishedDuringExtraction) { throw 'The final version appeared during extraction.' }
if ((Get-Content -LiteralPath (Join-Path $destination '.verified-release') -Raw).Trim() -ne "1.10.4 $($hash.ToLowerInvariant())") {
    throw 'Expected verification marker was not published.'
}
if ((Get-Content -LiteralPath (Join-Path $destination 'zapret-discord-youtube-1.10.4/bin/winws.exe') -Raw).Trim() -ne 'synthetic fixture') {
    throw 'The installed binary did not come from the fixture.'
}
if ((Get-Content -LiteralPath (Join-Path $previous '.verified-release') -Raw).Trim() -ne 'previous') { throw 'Previous release changed.' }
if (@(Get-ChildItem -LiteralPath $root -Force).Count -ne 3) { throw 'Unexpected files after retry.' }
Write-Output 'Recovered and verified'
''';
