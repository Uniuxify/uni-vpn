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
$destination = Join-Path $DestinationRoot $version
$packageRoot = Join-Path $destination "zapret-discord-youtube-$version"
$marker = Join-Path $destination '.verified-release'

if ((Test-Path -LiteralPath $marker) -and ((Get-Content -LiteralPath $marker -Raw).Trim() -eq "$version $expectedSha256")) {
    Write-Output "Verified Zapret $version is already present at $destination"
    exit 0
}
if (Test-Path -LiteralPath $destination) {
    if (Get-ChildItem -LiteralPath $destination -Force | Select-Object -First 1) {
        throw 'An existing Zapret directory has no matching verification marker. Inspect it before retrying.'
    }
}

New-Item -ItemType Directory -Path $destination -Force | Out-Null
$archive = Join-Path $destination 'zapret-release.zip'
try {
    Invoke-WebRequest -Uri $releaseUrl -OutFile $archive
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    $stream = [System.IO.File]::OpenRead($archive)
    try {
        $actualSha256 = ([System.BitConverter]::ToString($sha256.ComputeHash($stream))).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $stream.Dispose()
        $sha256.Dispose()
    }
    if ($actualSha256 -ne $expectedSha256) {
        throw "Zapret archive checksum mismatch. Expected $expectedSha256, got $actualSha256."
    }
    Expand-Archive -LiteralPath $archive -DestinationPath $destination -Force
    $strategies = @(Get-ChildItem -LiteralPath $packageRoot -Filter 'general*.bat' -File)
    if ($strategies.Count -eq 0) {
        throw 'The verified Zapret archive contained no strategies.'
    }
    Set-Content -LiteralPath $marker -Value "$version $expectedSha256" -Encoding Ascii
    Write-Output "Installed verified Zapret $version at $destination"
}
finally {
    if (Test-Path -LiteralPath $archive) { Remove-Item -LiteralPath $archive -Force }
}
