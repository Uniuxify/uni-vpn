$ErrorActionPreference = 'Stop'

$version = 'v26.10.31'
$expectedSha256 = '2e04a9995a6f2ad1b28c0bb25c708ecb2695e43a1c9c7889c4b6ac2b48cf7a6a'
$releaseUrl = "https://github.com/XTLS/Xray-core/releases/download/$version/Xray-windows-64.zip"
$workspace = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$destination = Join-Path $workspace "runtime/xray/$version"
$executable = Join-Path $destination 'xray.exe'

if (Test-Path -LiteralPath $executable) {
    Write-Output "Xray $version is already present at $destination"
    exit 0
}

New-Item -ItemType Directory -Path $destination -Force | Out-Null
$archive = Join-Path $destination 'Xray-windows-64.zip'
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
        throw "Xray archive checksum mismatch. Expected $expectedSha256, got $actualSha256."
    }
    Expand-Archive -LiteralPath $archive -DestinationPath $destination -Force
    if (-not (Test-Path -LiteralPath $executable)) {
        throw 'The verified Xray archive did not contain xray.exe.'
    }
    Write-Output "Installed verified Xray $version at $destination"
}
finally {
    if (Test-Path -LiteralPath $archive) { Remove-Item -LiteralPath $archive -Force }
}
