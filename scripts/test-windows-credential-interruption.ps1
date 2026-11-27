param([string]$FlutterPath = 'flutter')

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
if (Get-Process -Name uni_vpn_client -ErrorAction SilentlyContinue) {
    throw 'Close any existing Uni VPN window before testing credential interruption.'
}
$repository = Split-Path $PSScriptRoot -Parent
$flutter = (Get-Command -Name $FlutterPath -CommandType Application |
    Select-Object -First 1).Source
$work = Join-Path $repository ('test-results/uni-vpn-credential-interruption-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work -Force | Out-Null
$testArguments = @('test', 'integration_test/windows_credential_interruption_test.dart', '-d', 'windows', '--reporter', 'expanded')
$oldPhase = $env:UNI_VPN_CREDENTIAL_INTERRUPTION_PHASE
$oldDirectory = $env:UNI_VPN_CREDENTIAL_INTERRUPTION_DIR

function Invoke-CredentialPhase([string]$Phase) {
    # Windows PowerShell can emit native stderr as an error record. Check the
    # child exit code after redirection so verification still runs.
    $ErrorActionPreference = 'Continue'
    $env:UNI_VPN_CREDENTIAL_INTERRUPTION_PHASE = $Phase
    & $flutter @testArguments *> (Join-Path $work "$Phase.log")
    return $LASTEXITCODE
}

Push-Location -LiteralPath $repository
try {
    $env:UNI_VPN_CREDENTIAL_INTERRUPTION_DIR = $work
    $interruptExit = Invoke-CredentialPhase 'interrupt'

    # Run verification after any result so it can remove the isolated keys.
    $verifyExit = Invoke-CredentialPhase 'verify'

    if ($interruptExit -eq 0 -or -not (Test-Path -LiteralPath (Join-Path $work 'verified-before-commit'))) {
        Get-Content -LiteralPath (Join-Path $work 'interrupt.log') -Tail 25
        throw "The first runner did not exit at the expected checkpoint. See $work."
    }
    if ($verifyExit -ne 0) {
        Get-Content -LiteralPath (Join-Path $work 'verify.log') -Tail 25
        throw "Credential interruption verification failed. See $work."
    }
    Write-Output "The second runner recovered the prior snapshot and successfully retried the commit. Logs: $work"
} finally {
    $env:UNI_VPN_CREDENTIAL_INTERRUPTION_PHASE = $oldPhase
    $env:UNI_VPN_CREDENTIAL_INTERRUPTION_DIR = $oldDirectory
    Pop-Location
}
