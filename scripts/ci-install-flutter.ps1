param(
    [Parameter(Mandatory)]
    [string]$Destination
)

$ErrorActionPreference = 'Stop'
$version = '3.50.1'
$revision = 'ae9b586f34a8443573f82ef57c3bf914a908cbf7'
$tag = "refs/tags/$version"

git init $Destination
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
git -C $Destination remote add origin https://github.com/flutter/flutter.git
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
# Flutter uses the release tag to report its version in a shallow checkout.
git -C $Destination fetch --depth 1 --no-tags origin "${tag}:$tag"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
git -C $Destination -c core.longpaths=true checkout --detach $tag
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$actualRevision = git -C $Destination rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $actualRevision -ne $revision) {
    throw 'Flutter revision mismatch.'
}

$flutter = Join-Path $Destination $(if ($IsWindows) { 'bin/flutter.bat' } else { 'bin/flutter' })
$versionOutput = & $flutter --version
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$versionOutput | Write-Output
$versionLine = '^Flutter ' + [regex]::Escape($version) + '(\s|$)'
if (-not ($versionOutput -match $versionLine)) { throw 'Flutter version mismatch.' }
