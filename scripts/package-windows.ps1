param(
    [string]$BuildDirectory = (Join-Path $PSScriptRoot '../build/windows/x64/runner/Release'),
    [string]$OutputDirectory,
    [string]$XrayRoot = (Join-Path $PSScriptRoot '../runtime/xray')
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path $PSScriptRoot -Parent
$source = (Resolve-Path -LiteralPath $BuildDirectory).Path
$output = if ($OutputDirectory) { [IO.Path]::GetFullPath($OutputDirectory) } else { Join-Path $repository 'releases' }
$versionLine = Get-Content -LiteralPath (Join-Path $repository 'pubspec.yaml') | Where-Object { $_ -match '^version: ' }
$version = ($versionLine -replace '^version: ', '').Trim()
if ($version -notmatch '^\d+\.\d+\.\d+\+\d+$') { throw 'Invalid application version.' }
$name = "uni-vpn-client-$version-windows-x64-dev"
$license = Join-Path $repository 'LICENSE'
if (-not (Test-Path -LiteralPath $license -PathType Leaf)) {
    throw 'Missing application license.'
}
$archive = Join-Path $output "$name.zip"
if ($OutputDirectory -and ((Test-Path -LiteralPath $archive) -or (Test-Path -LiteralPath "$archive.sha256"))) {
    throw 'Package output already exists. Choose an empty output directory.'
}

function New-ReleaseArchive([string]$Directory, [string]$Archive) {
    Compress-Archive -LiteralPath $Directory -DestinationPath $Archive -CompressionLevel Optimal
    $hash = (Get-FileHash -LiteralPath $Archive -Algorithm SHA256).Hash.ToLowerInvariant()
    $archiveName = [IO.Path]::GetFileName($Archive)
    [IO.File]::WriteAllText("$Archive.sha256", "$hash  $archiveName`n")
}
$requiredFiles = @(
    'uni_vpn_client.exe',
    'flutter_windows.dll',
    'flutter_secure_storage_windows_plugin.dll',
    'data/app.so',
    'data/icudtl.dat',
    'data/flutter_assets/AssetManifest.bin',
    'data/flutter_assets/NOTICES.Z',
    'data/flutter_assets/assets/images/connect-off.png',
    'data/flutter_assets/assets/images/connect-on.png',
    'data/flutter_assets/scripts/install-xray.ps1',
    'data/flutter_assets/scripts/install-zapret.ps1'
)
foreach ($required in $requiredFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $source $required) -PathType Leaf)) { throw "Missing runner file: $required" }
}
$data = Join-Path $source 'data'
$xray = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'xray-package.json') -Raw | ConvertFrom-Json
$coreSource = Get-Item -LiteralPath (Join-Path $XrayRoot $xray.version)
if (!$coreSource.PSIsContainer -or ($coreSource.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'The Xray source must be a regular directory.'
}
foreach ($pin in $xray.files.PSObject.Properties) {
    $file = Get-Item -LiteralPath (Join-Path $coreSource.FullName $pin.Name) -Force
    if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -ne $pin.Value) {
        throw "Xray package file does not match the pin: $($pin.Name)"
    }
}
if (((Get-Item -LiteralPath $source -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -or
    (Get-ChildItem -LiteralPath $source -Recurse -Force | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint })) {
    throw 'Runner directory must not contain links or reparse points.'
}
$runnerCore = New-Item -ItemType Directory -Path (Join-Path $source "xray/$($xray.version)") -Force
foreach ($pin in $xray.files.PSObject.Properties) {
    $target = Join-Path $runnerCore.FullName $pin.Name
    if (Test-Path -LiteralPath $target -PathType Container) { throw "Expected a runner file: $target" }
    if ((Test-Path -LiteralPath $target -PathType Leaf) -and
        (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -eq $pin.Value) { continue }
    Copy-Item -LiteralPath (Join-Path $coreSource.FullName $pin.Name) -Destination $target -Force
}
$outputItem = New-Item -ItemType Directory -Path $output -Force
if ($outputItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Package output must be a regular directory.' }
$output = $outputItem.FullName
$staging = (New-Item -ItemType Directory -Path (Join-Path $output ('.package-' + [Guid]::NewGuid().ToString('N')))).FullName
$backup = Join-Path $staging 'previous'
$keepBackup = $false
try {
    # Copy runner files, Flutter data, and only the pinned Xray payload.
    $destination = (New-Item -ItemType Directory -Path (Join-Path $staging $name)).FullName
    Copy-Item -LiteralPath (Join-Path $source 'uni_vpn_client.exe') -Destination $destination
    Get-ChildItem -LiteralPath $source -Filter '*.dll' -File | Copy-Item -Destination $destination
    Copy-Item -LiteralPath $data -Destination $destination -Recurse
    $coreDestination = New-Item -ItemType Directory -Path (Join-Path $destination "xray/$($xray.version)") -Force
    foreach ($pin in $xray.files.PSObject.Properties) {
        Copy-Item -LiteralPath (Join-Path $runnerCore.FullName $pin.Name) -Destination $coreDestination.FullName
    }
    if (Test-Path -LiteralPath (Join-Path $source 'native_assets.json')) {
        Copy-Item -LiteralPath (Join-Path $source 'native_assets.json') -Destination $destination
    }
    Copy-Item -LiteralPath (Join-Path $repository 'docs/PORTABLE_WINDOWS.md') -Destination (Join-Path $destination 'README.md')
    Copy-Item -LiteralPath $license -Destination $destination
    $files = @(Get-ChildItem -LiteralPath $destination -File -Recurse | Sort-Object FullName | ForEach-Object {
        [ordered]@{
            path = $_.FullName.Substring($destination.Length + 1).Replace('\', '/')
            sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
            bytes = $_.Length
        }
    })
    [ordered]@{ version = $version; platform = 'windows-x64'; channel = 'development'; files = $files } |
        ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $destination 'manifest.json') -Encoding UTF8
    $stagedArchive = Join-Path $staging "$name.zip"
    New-ReleaseArchive $destination $stagedArchive
    if ($OutputDirectory) {
        Move-Item -LiteralPath $stagedArchive -Destination $archive
        Move-Item -LiteralPath "$stagedArchive.sha256" -Destination "$archive.sha256"
        Write-Output "Created development archive: $archive"
    } else {
        $current = Join-Path $output 'current'
        $stagedCurrent = (New-Item -ItemType Directory -Path (Join-Path $staging 'current')).FullName
        [IO.Directory]::Move($destination, (Join-Path $stagedCurrent $name))
        Move-Item -LiteralPath $stagedArchive,"$stagedArchive.sha256" -Destination $stagedCurrent
        if (Test-Path -LiteralPath $current) {
            $currentItem = Get-Item -LiteralPath $current -Force
            if (-not $currentItem.PSIsContainer -or $currentItem.FullName -ne $current -or
                ($currentItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                (Get-ChildItem -LiteralPath $current -Recurse -Force | Where-Object {
                    $_.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Hidden)
                })) {
                throw 'Current release must be a regular package directory without hidden files or links.'
            }
            $previousArchives = @(Get-ChildItem -LiteralPath $current -File -Filter 'uni-vpn-client-*-windows-x64-dev.zip')
            if ($previousArchives.Count -gt 1) { throw 'Expected at most one current release archive.' }
            $hasArchive = $previousArchives.Count -eq 1
            if ($hasArchive) {
                $oldName = $previousArchives[0].BaseName
            } else {
                $oldManifest = Get-Content -LiteralPath (Join-Path $current 'manifest.json') -Raw | ConvertFrom-Json
                if ($oldManifest.version -isnot [string] -or $oldManifest.version -notmatch '^\d+\.\d+\.\d+\+\d+$') {
                    throw 'Invalid current release version.'
                }
                $oldName = "uni-vpn-client-$($oldManifest.version)-windows-x64-dev"
            }
            $history = New-Item -ItemType Directory -Path (Join-Path $output 'history') -Force
            if ($history.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Release history must be a regular directory.' }
            $stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fffffff')
            $archiveStage = (New-Item -ItemType Directory -Path (Join-Path $staging "$oldName-$stamp")).FullName
            [IO.Directory]::Move($current, $backup)
            $keepBackup = $true
            try {
                if ($hasArchive) {
                    $previousZip = Join-Path $backup "$oldName.zip"
                    Copy-Item -LiteralPath $previousZip,"$previousZip.sha256" -Destination $archiveStage
                    $archivedZip = Join-Path $archiveStage "$oldName.zip"
                    $hash = (Get-FileHash -LiteralPath $archivedZip -Algorithm SHA256).Hash.ToLowerInvariant()
                    $checksum = (Get-Content -LiteralPath "$archivedZip.sha256" -Raw).TrimEnd()
                    if ($checksum -cne "$hash  $oldName.zip") { throw 'Previous release archive checksum mismatch.' }
                } else {
                    $oldPackage = Join-Path $staging $oldName
                    Copy-Item -LiteralPath $backup -Destination $oldPackage -Recurse
                    New-ReleaseArchive $oldPackage (Join-Path $archiveStage "$oldName.zip")
                }
                [IO.Directory]::Move($archiveStage, (Join-Path $history.FullName "$oldName-$stamp"))
                [IO.Directory]::Move($stagedCurrent, $current)
            } catch {
                [IO.Directory]::Move($backup, $current)
                $keepBackup = $false
                throw
            }
            $keepBackup = $false
        } else {
            [IO.Directory]::Move($stagedCurrent, $current)
        }
        Write-Output "Current development build: $current"
    }
} finally {
    $item = Get-Item -LiteralPath $staging -Force
    if ($item.FullName -ne $staging -or $item.Parent.FullName -ne (Get-Item -LiteralPath $output).FullName -or
        ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Package staging directory changed unexpectedly.'
    }
    if (-not $keepBackup) { Remove-Item -LiteralPath $item.FullName -Recurse -Force }
}
