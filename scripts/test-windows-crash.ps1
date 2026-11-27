param([string]$FlutterPath = 'flutter')

$ErrorActionPreference = 'Stop'
$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run the crash smoke test from an administrator PowerShell.'
}
if (Get-Process -Name uni_vpn_client,winws,winws2 -ErrorAction SilentlyContinue) {
    throw 'Close any existing Uni VPN or Zapret instance before testing.'
}

function Get-ProbeRoute([string]$Address) {
    $route = Find-NetRoute -RemoteIPAddress $Address -ErrorAction SilentlyContinue |
        Where-Object DestinationPrefix | Select-Object -First 1
    if ($route) {
        return [pscustomobject]@{
            Index = $route.InterfaceIndex
            Alias = $route.InterfaceAlias
            Prefix = $route.DestinationPrefix
            NextHop = $route.NextHop
        }
    }
}

function Get-PublicIPv4 {
    $value = curl.exe --disable --ipv4 --noproxy '*' --silent --fail --max-time 10 'https://api.ipify.org/'
    $address = $null
    if ($LASTEXITCODE -ne 0 -or -not [Net.IPAddress]::TryParse([string]$value, [ref]$address) -or
        $address.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) {
        throw 'The public IPv4 control did not return a usable address.'
    }
    return $address.ToString()
}

$probeAddresses = @('1.1.1.1', '8.8.8.8', '2606:4700:4700::1111')
$physicalRoute = Get-ProbeRoute $probeAddresses[0]
if (-not $physicalRoute -or -not (Get-NetAdapter -Physical | Where-Object { $_.ifIndex -eq $physicalRoute.Index -and $_.Status -eq 'Up' })) {
    throw 'An active physical IPv4 route is required before the crash smoke test.'
}
$baselineRoutes = ConvertTo-Json -Compress -InputObject @($probeAddresses | ForEach-Object { Get-ProbeRoute $_ })
$baselineDns = @((Get-DnsClientServerAddress -InterfaceIndex $physicalRoute.Index -AddressFamily IPv4).ServerAddresses)
$baselineIPv4 = Get-PublicIPv4

$repository = Split-Path $PSScriptRoot -Parent
$flutter = (Get-Command -Name $FlutterPath -CommandType Application |
    Select-Object -First 1).Source
$expectedRunner = Join-Path $repository 'build/windows/x64/runner/Debug/uni_vpn_client.exe'
$runDirectory = Join-Path $repository ('test-results/windows-crash-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $runDirectory -Force | Out-Null
$marker = Join-Path $runDirectory 'ready.txt'
$log = Join-Path $runDirectory 'flutter.log'
$testJob = Start-Job -ArgumentList $repository,$flutter,$marker,$log -ScriptBlock {
    param($RepositoryPath, $FlutterExecutable, $ReadyMarker, $FlutterLog)
    Set-Location -LiteralPath $RepositoryPath
    $env:UNI_VPN_LIVE_TUN_TEST = '1'
    $env:UNI_VPN_LIVE_ZAPRET_TEST = '1'
    $env:UNI_VPN_LIVE_ZAPRET_APP_CONNECT = '1'
    $env:UNI_VPN_LIVE_ZAPRET_STRATEGY = 'general (ALT11).bat'
    $env:UNI_VPN_LIVE_CRASH_MARKER = $ReadyMarker
    & $FlutterExecutable test integration_test/windows_live_tun_test.dart -d windows *> $FlutterLog
    $LASTEXITCODE
}

try {
    $deadline = (Get-Date).AddSeconds(150)
    while (-not (Test-Path -LiteralPath $marker) -and $testJob.State -eq 'Running' -and (Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 250
    }
    if (-not (Test-Path -LiteralPath $marker)) {
        throw "The native test never reached the crash checkpoint. See $log."
    }
    $runnerId = [int](Get-Content -LiteralPath $marker -Raw).Trim()
    $runner = Get-Process -Id $runnerId
    if ($runner.Path -ne $expectedRunner) {
        throw 'The reported process is not the workspace Debug runner.'
    }
    $children = @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $runnerId" |
        Where-Object { $_.Name -in 'xray.exe', 'winws.exe' })
    if ($children.Count -ne 2 -or @($children.Name | Sort-Object -Unique).Count -ne 2) {
        throw 'The checkpoint must have one owned Xray and one owned Zapret process.'
    }
    $ownedProcesses = @($children | ForEach-Object { Get-Process -Id $_.ProcessId })
    foreach ($address in $probeAddresses) {
        if ((Get-ProbeRoute $address).Alias -ne 'uni-vpn') {
            throw 'A probe route did not use Uni VPN at the crash checkpoint.'
        }
    }
    Write-Output 'Crash checkpoint reached with active IPv4 and IPv6 routes and both owned processes.'
    Stop-Process -InputObject $runner -Force
    if (-not $runner.WaitForExit(10000)) { throw 'The test runner did not exit.' }
    foreach ($child in $ownedProcesses) {
        if (-not $child.WaitForExit(10000)) { throw "Owned $($child.ProcessName) process survived the runner." }
    }

    $deadline = (Get-Date).AddSeconds(20)
    do {
        $currentRoutes = ConvertTo-Json -Compress -InputObject @($probeAddresses | ForEach-Object { Get-ProbeRoute $_ })
        $activeTun = Get-NetAdapter -Name 'uni-vpn' -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up'
        if ($currentRoutes -eq $baselineRoutes -and -not $activeTun) { break }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    if ($currentRoutes -ne $baselineRoutes -or $activeTun) {
        throw 'Windows did not restore all probe routes after the runner terminated.'
    }
    $currentDns = @((Get-DnsClientServerAddress -InterfaceIndex $physicalRoute.Index -AddressFamily IPv4).ServerAddresses)
    if (($currentDns -join ',') -ne ($baselineDns -join ',') -or (Get-PublicIPv4) -ne $baselineIPv4) {
        throw 'DNS configuration or public IPv4 did not return to baseline.'
    }
    Write-Output 'Both owned processes exited and Windows restored routes, DNS configuration, and public IPv4.'
    Write-Output "Flutter log: $log"
} finally {
    # Give the test's normal cleanup time to run if the checkpoint failed.
    if (-not (Wait-Job -Job $testJob -Timeout 45)) { Stop-Job -Job $testJob }
    Remove-Job -Job $testJob
}
