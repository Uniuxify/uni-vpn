param(
    [string]$Version = '1.10.4',
    [string]$Sha256 = '291af673bd0238506f9548e0e94ca0abf244000f4c9a06960544fb01c5f97b34',
    [string]$DestinationRoot = ''
)

$ErrorActionPreference = 'Stop'

if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid Zapret release version.' }
if ($Sha256 -notmatch '^[0-9a-fA-F]{64}$') { throw 'Invalid Zapret SHA-256 digest.' }
$version = $Version
$expectedSha256 = $Sha256.ToLowerInvariant()
$releaseUrl = "https://github.com/Flowseal/zapret-discord-youtube/releases/download/$version/zapret-discord-youtube-$version.zip"
$workspace = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
if (-not $DestinationRoot) { $DestinationRoot = Join-Path $workspace 'runtime/zapret' }
$root = [System.IO.Path]::GetFullPath($DestinationRoot)
$destination = Join-Path $root $version
$marker = Join-Path $destination '.verified-release'

function Test-PackageLayout([string]$Directory) {
    $package = Join-Path $Directory "zapret-discord-youtube-$version"
    foreach ($name in @('bin/winws.exe', 'bin/WinDivert.dll', 'bin/WinDivert64.sys', 'lists/list-google.txt')) {
        if (-not (Test-Path -LiteralPath (Join-Path $package $name) -PathType Leaf)) { return $false }
    }
    return [bool](Get-ChildItem -LiteralPath $package -Filter 'general*.bat' -File | Select-Object -First 1)
}

if ((Test-Path -LiteralPath $marker -PathType Leaf) -and
    ((Get-Content -LiteralPath $marker -Raw).Trim() -eq "$version $expectedSha256") -and
    (Test-PackageLayout $destination)) {
    Write-Output "Verified Zapret $version is already present at $destination"
    exit 0
}
if (Test-Path -LiteralPath $destination) {
    throw 'An existing Zapret directory is incomplete or unverified. Inspect it before retrying.'
}

# Use the modules for this PowerShell host even when launched from another PowerShell edition.
Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Utility/Microsoft.PowerShell.Utility.psd1') -Force
Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Archive/Microsoft.PowerShell.Archive.psd1') -Force

New-Item -ItemType Directory -Path $root -Force | Out-Null
$root = (Resolve-Path -LiteralPath $root).ProviderPath
$destination = Join-Path $root $version
$staging = Join-Path $root ".zapret-$version-$([guid]::NewGuid().ToString('N')).staging"
New-Item -ItemType Directory -Path $staging | Out-Null
$archive = Join-Path $staging 'zapret-release.zip'
try {
    Invoke-WebRequest -Uri $releaseUrl -OutFile $archive
    $actualSha256 = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualSha256 -ne $expectedSha256) {
        throw "Zapret archive checksum mismatch. Expected $expectedSha256, got $actualSha256."
    }
    Expand-Archive -LiteralPath $archive -DestinationPath $staging
    if (-not (Test-PackageLayout $staging)) {
        throw 'The verified Zapret archive is missing required files.'
    }
    Remove-Item -LiteralPath $archive
    Set-Content -LiteralPath (Join-Path $staging '.verified-release') -Value "$version $expectedSha256" -Encoding Ascii
    # Directory.Move fails if a concurrent installer already published this version.
    [System.IO.Directory]::Move($staging, $destination)
    Write-Output "Installed verified Zapret $version at $destination"
}
finally {
    if (Test-Path -LiteralPath $staging) {
        $item = Get-Item -LiteralPath $staging -Force
        if ($item.FullName -ne $staging -or
            $item.Parent.FullName -ne $root -or
            ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
            throw 'The temporary Zapret directory changed unexpectedly.'
        }
        Remove-Item -LiteralPath $item.FullName -Recurse -Force
    }
}
