param(
    [string]$DestinationRoot = (Join-Path (Resolve-Path (Join-Path $PSScriptRoot '..')).Path 'runtime/xray'),
    [switch]$Repair
)

$ErrorActionPreference = 'Stop'
$version = 'v26.10.31'
$expectedSha256 = '2e04a9995a6f2ad1b28c0bb25c708ecb2695e43a1c9c7889c4b6ac2b48cf7a6a'
$releaseUrl = "https://github.com/XTLS/Xray-core/releases/download/$version/Xray-windows-64.zip"
$root = [System.IO.Path]::GetFullPath($DestinationRoot)
$requiredFiles = @('xray.exe', 'wintun.dll', 'geoip.dat', 'geosite.dat')

function Test-PackageLayout([string]$Directory) {
    foreach ($name in $requiredFiles) {
        $entry = Get-Item -LiteralPath (Join-Path $Directory $name) -Force -ErrorAction SilentlyContinue
        if (-not $entry -or $entry.PSIsContainer -or
            ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    }
    return $true
}

function Get-InstallDirectory {
    $entry = Get-Item -LiteralPath $destination -Force -ErrorAction SilentlyContinue
    if ($entry -and (-not $entry.PSIsContainer -or
        ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw 'The Xray installation path is not a regular directory.'
    }
    return $entry
}

function Test-VerifiedInstallation {
    if (-not (Get-InstallDirectory)) { return $false }
    $marker = Get-Item -LiteralPath (Join-Path $destination '.verified-release') -Force -ErrorAction SilentlyContinue
    if (-not $marker -or $marker.PSIsContainer -or
        ($marker.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    $markerText = [string](Get-Content -LiteralPath $marker.FullName -Raw)
    return ($markerText.Trim() -eq "$version $expectedSha256") -and
        (Test-PackageLayout $destination)
}

New-Item -ItemType Directory -Path $root -Force | Out-Null
$rootItem = Get-Item -LiteralPath $root -Force
if ($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    throw 'The Xray installation root must be a regular directory.'
}
$root = $rootItem.FullName
$destination = Join-Path $root $version
if (-not $Repair -and (Test-VerifiedInstallation)) {
    Write-Output "Verified Xray $version is already installed."
    return
}

# Use the modules for this PowerShell host even when launched from another PowerShell edition.
Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Utility/Microsoft.PowerShell.Utility.psd1') -Force
Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Archive/Microsoft.PowerShell.Archive.psd1') -Force

$operation = [guid]::NewGuid().ToString('N')
$staging = Join-Path $root ".xray-$version-$operation.staging"
$backup = Join-Path $root ".xray-$version-$operation.incomplete"
New-Item -ItemType Directory -Path $staging | Out-Null
$archive = Join-Path $staging 'Xray-windows-64.zip'
try {
    Invoke-WebRequest -Uri $releaseUrl -OutFile $archive
    $actualSha256 = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualSha256 -ne $expectedSha256) {
        throw 'Xray archive checksum mismatch.'
    }
    Expand-Archive -LiteralPath $archive -DestinationPath $staging
    if (-not (Test-PackageLayout $staging)) {
        throw 'The verified Xray archive is missing required files.'
    }
    Remove-Item -LiteralPath $archive -Force
    Set-Content -LiteralPath (Join-Path $staging '.verified-release') -Value "$version $expectedSha256" -NoNewline -Encoding Ascii
    if (-not $Repair -and (Test-VerifiedInstallation)) {
        Write-Output "Verified Xray $version is already installed."
        return
    }
    $incomplete = Get-InstallDirectory
    if ($incomplete) {
        [IO.Directory]::Move($incomplete.FullName, $backup)
    }
    try {
        [IO.Directory]::Move($staging, $destination)
    }
    catch {
        if ($incomplete -and -not (Test-Path -LiteralPath $destination)) {
            [IO.Directory]::Move($backup, $destination)
        }
        throw
    }
    Write-Output "Installed verified Xray $version."
}
finally {
    if (Test-Path -LiteralPath $staging) {
        $entry = Get-Item -LiteralPath $staging -Force
        if ($entry.FullName -ne $staging -or $entry.Parent.FullName -ne $root -or
            ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'The temporary Xray directory changed unexpectedly.'
        }
        Remove-Item -LiteralPath $entry.FullName -Recurse -Force
    }
}
