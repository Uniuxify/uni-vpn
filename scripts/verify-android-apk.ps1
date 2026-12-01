param(
    [Parameter(Mandatory)]
    [string]$ApkPath,
    [string]$AndroidSdkDirectory = $env:ANDROID_HOME
)

$ErrorActionPreference = 'Stop'
if (-not $AndroidSdkDirectory) { throw 'Set ANDROID_HOME or pass -AndroidSdkDirectory.' }
$apk = (Resolve-Path -LiteralPath $ApkPath).Path
$tool = if ($IsWindows) { 'apksigner.bat' } else { 'apksigner' }
$signer = Join-Path $AndroidSdkDirectory "build-tools/36.0.0/$tool"
& $signer verify --verbose $apk
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$ruleHashes = @{
    'geoip.dat' = 'ce90dc02a81528109c99d769e1f8fe3071ded6b02a574f31e62d8f4eee312563'
    'geosite.dat' = '9ee94acb06e2f795831fb1589c0dc7af9242b0fb8d9196afd981b915b1097ed3'
}

$archive = [IO.Compression.ZipFile]::OpenRead($apk)
try {
    foreach ($abi in 'arm64-v8a', 'armeabi-v7a', 'x86_64') {
        foreach ($library in 'libflutter.so', 'libgojni.so') {
            $entry = $archive.GetEntry("lib/$abi/$library")
            if (-not $entry -or $entry.Length -eq 0) {
                throw "APK is missing $library for $abi."
            }
        }
    }
    foreach ($rule in $ruleHashes.GetEnumerator()) {
        $entry = $archive.GetEntry("assets/xray-geodata/$($rule.Key)")
        if (-not $entry) { throw "APK is missing $($rule.Key)." }
        $stream = $entry.Open()
        try {
            if ((Get-FileHash -InputStream $stream -Algorithm SHA256).Hash -ne $rule.Value) {
                throw "APK $($rule.Key) checksum mismatch."
            }
        } finally {
            $stream.Dispose()
        }
    }
} finally {
    $archive.Dispose()
}

Write-Output 'Verified Android APK signature, native library coverage, and rule-data hashes.'
