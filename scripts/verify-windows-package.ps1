param(
    [Parameter(Mandatory)]
    [string]$ArchivePath
)

$ErrorActionPreference = 'Stop'
$archive = Get-Item -LiteralPath $ArchivePath
$sidecar = (Get-Content -LiteralPath "$($archive.FullName).sha256" -Raw).TrimEnd()
if ($sidecar -notmatch '^([0-9a-f]{64})  (.+)$' -or $Matches[2] -cne $archive.Name) {
    throw 'Invalid Windows archive checksum sidecar.'
}
$expectedHash = $Matches[1]
if ((Get-FileHash -LiteralPath $archive.FullName -Algorithm SHA256).Hash -ne $expectedHash) {
    throw 'Windows archive checksum mismatch.'
}
$xray = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'xray-package.json') -Raw | ConvertFrom-Json
$coreHashes = @{}
foreach ($pin in $xray.files.PSObject.Properties) {
    $coreHashes["xray/$($xray.version)/$($pin.Name)"] = $pin.Value
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead($archive.FullName)
try {
    $root = [IO.Path]::GetFileNameWithoutExtension($archive.Name) + '/'
    $files = @{}
    $segment = '[a-z0-9_-](?:[a-z0-9_.+ -]*[a-z0-9_+-])?'
    foreach ($entry in $zip.Entries) {
        $name = $entry.FullName.Replace('\', '/')
        if (-not $name.StartsWith($root, [StringComparison]::Ordinal)) {
            throw 'Windows archive contains an entry outside its package directory.'
        }
        $path = $name.Substring($root.Length)
        $directory = $name.EndsWith('/') -and $entry.Length -eq 0
        if ($directory -and $path.Length -eq 0) { continue }
        if ($directory) { $path = $path.Substring(0, $path.Length - 1) }
        if ($path -notmatch "\A$segment(?:/$segment)*\z" -or $files.ContainsKey($path)) {
            throw 'Windows archive contains an invalid or duplicate file path.'
        }
        if ($directory) { continue }
        $files.Add($path, $entry)
    }
    $requiredFiles = @(
        'manifest.json',
        'README.md',
        'LICENSE',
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
    foreach ($required in @($requiredFiles) + @($coreHashes.Keys)) {
        if (-not $files.ContainsKey($required)) { throw "Missing Windows package file: $required" }
    }

    $reader = [IO.StreamReader]::new($files['manifest.json'].Open())
    try { $manifest = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
    if ($manifest.platform -ne 'windows-x64' -or $manifest.version -notmatch '^\d+\.\d+\.\d+\+\d+$') {
        throw 'Invalid Windows package manifest metadata.'
    }
    $files.Remove('manifest.json')
    $count = $files.Count
    foreach ($file in $manifest.files) {
        if ($file.path -isnot [string] -or -not $files.ContainsKey($file.path)) {
            throw 'Windows package manifest lists a missing or duplicate file.'
        }
        $entry = $files[$file.path]
        if ($entry.Length -ne $file.bytes -or $file.sha256 -notmatch '^[0-9a-f]{64}$') {
            throw "Invalid size or checksum in Windows package manifest: $($file.path)"
        }
        $stream = $entry.Open()
        try { $hash = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash } finally { $stream.Dispose() }
        if ($hash -ne $file.sha256) { throw "Windows package file checksum mismatch: $($file.path)" }
        if ($coreHashes.ContainsKey($file.path) -and $hash -ne $coreHashes[$file.path]) {
            throw "Xray package file does not match the pin: $($file.path)"
        }
        $files.Remove($file.path)
    }
    if ($files.Count -gt 0) { throw 'Windows archive contains files missing from its manifest.' }
    Write-Output "Verified Windows archive checksum and $count packaged files."
}
finally { $zip.Dispose() }
