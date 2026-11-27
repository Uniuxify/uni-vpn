param(
    [string]$Version = '1.10.4',
    [string]$Sha256 = '291af673bd0238506f9548e0e94ca0abf244000f4c9a06960544fb01c5f97b34',
    [string]$DestinationRoot = '',
    [switch]$Repair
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

function Test-PackageLayout([string]$Directory) {
    $package = Join-Path $Directory "zapret-discord-youtube-$version"
    foreach ($path in @($package, (Join-Path $package 'bin'), (Join-Path $package 'lists'))) {
        $packageDirectory = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        if (-not $packageDirectory -or -not $packageDirectory.PSIsContainer -or
            ($packageDirectory.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    }
    foreach ($name in @('bin/winws.exe', 'bin/WinDivert.dll', 'bin/WinDivert64.sys', 'lists/list-google.txt')) {
        $file = Get-Item -LiteralPath (Join-Path $package $name) -Force -ErrorAction SilentlyContinue
        if (-not $file -or $file.PSIsContainer -or
            ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    }
    return [bool](Get-ChildItem -LiteralPath $package -Filter 'general*.bat' -File |
        Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
        Select-Object -First 1)
}

function Get-InstallDirectory {
    $item = Get-Item -LiteralPath $destination -Force -ErrorAction SilentlyContinue
    if ($item -and (-not $item.PSIsContainer -or
        ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw 'The Zapret installation path is not a regular directory.'
    }
    return $item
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
    throw 'The Zapret installation root must be a regular directory.'
}
$root = $rootItem.FullName
$destination = Join-Path $root $version
if (-not $Repair -and (Test-VerifiedInstallation)) {
    Write-Output "Verified Zapret $version is already installed."
    return
}

# Use the modules for this PowerShell host even when launched from another PowerShell edition.
Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Utility/Microsoft.PowerShell.Utility.psd1') -Force
Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Archive/Microsoft.PowerShell.Archive.psd1') -Force

$operation = [guid]::NewGuid().ToString('N')
$staging = Join-Path $root ".zapret-$version-$operation.staging"
$backup = Join-Path $root ".zapret-$version-$operation.incomplete"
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
    if (-not $Repair -and (Test-VerifiedInstallation)) {
        Write-Output "Verified Zapret $version is already installed."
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
    Write-Output "Installed verified Zapret $version."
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
