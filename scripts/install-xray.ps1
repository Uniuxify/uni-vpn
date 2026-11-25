param(
    [string]$DestinationRoot = (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..')).Path 'runtime/xray')
)

$ErrorActionPreference = 'Stop'
$version = 'v26.10.31'
$expectedSha256 = '2e04a9995a6f2ad1b28c0bb25c708ecb2695e43a1c9c7889c4b6ac2b48cf7a6a'
$releaseUrl = "https://github.com/XTLS/Xray-core/releases/download/$version/Xray-windows-64.zip"
$root = [System.IO.Path]::GetFullPath($DestinationRoot)
$destination = [System.IO.Path]::GetFullPath((Join-Path $root $version))
$staging = [System.IO.Path]::GetFullPath((Join-Path $root "$version.download-$PID"))
$rootPrefix = $root.TrimEnd([System.IO.Path]::DirectorySeparatorChar) + [System.IO.Path]::DirectorySeparatorChar
if (-not $destination.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase) -or
    -not $staging.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw 'Xray installation paths must stay within the selected root.'
}
$marker = Join-Path $destination '.verified-release'
$requiredFiles = @('xray.exe', 'wintun.dll', 'geoip.dat', 'geosite.dat')

if (Test-Path -LiteralPath $destination) {
    $verified = (Test-Path -LiteralPath $marker) -and
        ((Get-Content -LiteralPath $marker -Raw).Trim() -eq "$version $expectedSha256")
    foreach ($name in $requiredFiles) {
        $verified = $verified -and (Test-Path -LiteralPath (Join-Path $destination $name))
    }
    if ($verified) {
        Write-Output "Verified Xray $version is already installed."
        exit 0
    }
    throw 'An unverified Xray directory already exists. Remove it manually before installing.'
}
if (Test-Path -LiteralPath $staging) {
    throw 'A previous Xray download directory already exists. Remove it manually before installing.'
}

# Use the modules for this PowerShell host even when launched from another PowerShell edition.
Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Utility/Microsoft.PowerShell.Utility.psd1') -Force
Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Archive/Microsoft.PowerShell.Archive.psd1') -Force

New-Item -ItemType Directory -Path $root -Force | Out-Null
New-Item -ItemType Directory -Path $staging | Out-Null
$archive = Join-Path $staging 'Xray-windows-64.zip'
try {
    Invoke-WebRequest -Uri $releaseUrl -OutFile $archive
    $actualSha256 = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualSha256 -ne $expectedSha256) {
        throw 'Xray archive checksum mismatch.'
    }
    Expand-Archive -LiteralPath $archive -DestinationPath $staging
    foreach ($name in $requiredFiles) {
        if (-not (Test-Path -LiteralPath (Join-Path $staging $name))) {
            throw "Verified Xray archive is missing $name."
        }
    }
    Remove-Item -LiteralPath $archive -Force
    Set-Content -LiteralPath (Join-Path $staging '.verified-release') -Value "$version $expectedSha256" -NoNewline -Encoding Ascii
    Move-Item -LiteralPath $staging -Destination $destination
    Write-Output "Installed verified Xray $version."
}
finally {
    if (Test-Path -LiteralPath $staging) {
        Remove-Item -LiteralPath $staging -Recurse -Force
    }
}
