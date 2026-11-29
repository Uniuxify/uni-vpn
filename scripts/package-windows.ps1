param(
    [string]$BuildDirectory = (Join-Path $PSScriptRoot '../build/windows/x64/runner/Release'),
    [string]$OutputDirectory = (Join-Path $PSScriptRoot '../artifacts'),
    [string]$XrayRoot = (Join-Path $PSScriptRoot '../runtime/xray')
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path $PSScriptRoot -Parent
$source = (Resolve-Path -LiteralPath $BuildDirectory).Path
$output = [IO.Path]::GetFullPath($OutputDirectory)
$versionLine = Get-Content -LiteralPath (Join-Path $repository 'pubspec.yaml') | Where-Object { $_ -match '^version: ' }
$version = ($versionLine -replace '^version: ', '').Trim()
if ($version -notmatch '^\d+\.\d+\.\d+\+\d+$') { throw 'Invalid application version.' }
$name = "uni-vpn-client-$version-windows-x64-dev"
$license = Join-Path $repository 'LICENSE'
if (-not (Test-Path -LiteralPath $license -PathType Leaf)) {
    throw 'Missing application license.'
}
$destination = Join-Path $output $name
$archive = "$destination.zip"
if ((Test-Path -LiteralPath $destination) -or (Test-Path -LiteralPath $archive)) {
    throw 'Package output already exists. Choose an empty output directory.'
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
if (Get-ChildItem -LiteralPath $source -Recurse -Force | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }) {
    throw 'Runner directory must not contain links or reparse points.'
}
# Copy runner files, Flutter data, and only the pinned Xray payload.
New-Item -ItemType Directory -Path $destination -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $source 'uni_vpn_client.exe') -Destination $destination
Get-ChildItem -LiteralPath $source -Filter '*.dll' -File | Copy-Item -Destination $destination
Copy-Item -LiteralPath $data -Destination $destination -Recurse
$coreDestination = New-Item -ItemType Directory -Path (Join-Path $destination "xray/$($xray.version)") -Force
foreach ($pin in $xray.files.PSObject.Properties) {
    Copy-Item -LiteralPath (Join-Path $coreSource.FullName $pin.Name) -Destination $coreDestination.FullName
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
Compress-Archive -LiteralPath $destination -DestinationPath $archive -CompressionLevel Optimal
$hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText("$archive.sha256", "$hash  $name.zip`n")
Write-Output "Created development archive: $archive"
