param([string]$ArchivePath)

$ErrorActionPreference = 'Stop'
$repository = Split-Path $PSScriptRoot -Parent
$archiveHash = 'fb99f04acf379cc2957c1e1d0ce2b3c0005d3f49974a44c09a11242a0562c1ca'
$libraryHash = '4c90532f61ff8363e7fcf52e064ff1aa66d065e06afbadc0ea4c6acf384c452f'
$directory = (New-Item -ItemType Directory -Force -Path (Join-Path $repository 'runtime/libxray/v26.10.31')).FullName
$target = Join-Path $directory 'libXray.aar'
$download = Join-Path $directory ('libxray-download-' + [guid]::NewGuid().ToString('N') + '.zip')
$stagedLibrary = "$download.aar"
try {
    # Android uses the same pinned rule data as the Windows distribution.
    & (Join-Path $PSScriptRoot 'install-xray.ps1')
    if (-not $ArchivePath) {
        $ArchivePath = $download
        Invoke-WebRequest -TimeoutSec 120 -UseBasicParsing -Uri 'https://github.com/XTLS/libXray/releases/download/v26.10.31/libxray-android.zip' -OutFile $ArchivePath
    }
    $archive = Get-Item -LiteralPath $ArchivePath
    if ((Get-FileHash -LiteralPath $archive.FullName -Algorithm SHA256).Hash -ne $archiveHash) {
        throw 'Android libXray archive checksum mismatch.'
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($archive.FullName)
    try {
        $entry = $zip.GetEntry('libxray-android/libXray.aar')
        if (-not $entry) { throw 'Android libXray AAR is missing.' }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $stagedLibrary)
    } finally {
        $zip.Dispose()
    }
    if ((Get-FileHash -LiteralPath $stagedLibrary -Algorithm SHA256).Hash -ne $libraryHash) {
        throw 'Android libXray AAR checksum mismatch.'
    }
    Move-Item -LiteralPath $stagedLibrary -Destination $target -Force
    "Installed verified Android libXray v26.10.31 in $directory."
} finally {
    foreach ($path in $download, $stagedLibrary) {
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
    }
}
