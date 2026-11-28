# Windows system tunnel smoke test

Status: Manual release gate. Run on Windows with a working VLESS + REALITY subscription and administrator rights. Record the results without sharing credentials, subscription URLs, or public IP addresses.

## Start the portable release

On a machine with the Windows runtime installed, the repeatable startup check verifies a trusted locally built ZIP, reads the embedded UAC manifest, and attempts to start the exact EXE from an empty working directory. It checks that the manifest requires administrator rights with UI access disabled. Under a standard token it also checks that Windows rejects direct process creation with `ERROR_ELEVATION_REQUIRED`. From an administrator terminal it checks the native portrait window, its monitor work area, the Flutter child size, and a normal close. Run it with Uni VPN closed:

```powershell
powershell -NoProfile -File scripts/test-windows-portable-startup.ps1 -ArchivePath 'C:\path\to\uni-vpn-client-0.1.0+1-windows-x64-dev.zip'
```

The script does not click through screens or connect a tunnel. Use the following manual checks for visible navigation and clean-machine compatibility.

Verify the ZIP and manifest using the [portable preview instructions](PORTABLE_WINDOWS.md). Extract the archive on a test machine with no previous Uni VPN installation. Record the Windows edition and build, display scaling, and whether the Microsoft Visual C++ v14 x64 runtime was present before the test. If it was missing, install it and record the installed version. Open the extracted executable from an unelevated Explorer session with UAC enabled. First decline elevation and verify the app stays closed. Open it again, approve elevation, and check that it opens the portrait Home window, switches to Routing and Settings, and closes normally. Record whether the Settings dependency installs and system tunnel checks below were exercised from the packaged application or from the development test runner.

On a short display at 150% scaling, verify that the entire window opens above the taskbar and the navigation is reachable. On a two-monitor setup with different scales, move the window between monitors. Confirm it remains within the destination monitor's work area and can still resize vertically.

## Edit paths from the graph

Open a destination node in Routing. Change **Path enabled** and select **Move up** or **Move down** under **Path order**, then save. Reopen the application and verify the list order and enabled state. Open another graph node, choose **Delete path**, and confirm. The path must disappear from both Routing views. The native test runner covers this journey with temporary policy storage and does not start networking.

## Recover an interrupted credential save

Close Uni VPN and run `powershell -NoProfile -File scripts/test-windows-credential-interruption.ps1` from the repository. The first native runner exits after reading back a new encrypted snapshot and before replacing its selection file. A second runner checks that it still reads the previously committed profiles and subscription together, retries the write, and removes the two isolated test keys. The script saves stage logs under `test-results/`. The check uses synthetic profiles, requires no administrator token, and does not start TUN.

## Install Xray from Settings

The opt-in native smoke starts with damaged files and a valid release marker in a temporary support directory. It exercises the Settings repair button, downloads the pinned official archive from GitHub, verifies the installed files and marker, checks that the previous directory was preserved, and runs the installed binary with `version`. It does not require administrator rights, a subscription, or a TUN connection.

```powershell
$env:UNI_VPN_LIVE_XRAY_INSTALL_TEST = '1'
flutter test integration_test/app_smoke_test.dart -d windows --plain-name 'Windows Settings installs and launches the pinned Xray release'
Remove-Item Env:UNI_VPN_LIVE_XRAY_INSTALL_TEST
```

## Install Zapret from Settings

The opt-in native smoke uses temporary app storage. It creates damaged files with a valid verification marker for the build's pinned Zapret version, then downloads and verifies the replacement from Settings. It checks the strategy list, preserved directory, and unchanged preference from an older build. It does not start WinDivert or change network routes.

```powershell
$env:UNI_VPN_LIVE_ZAPRET_INSTALL_TEST = '1'
flutter test integration_test/app_smoke_test.dart -d windows --plain-name 'Windows Settings installs the pinned verified Zapret release'
Remove-Item Env:UNI_VPN_LIVE_ZAPRET_INSTALL_TEST
```

To validate the compiled hostname-exclusion arguments with the pinned Winws binary, use an administrator PowerShell and run the dry-run contract. It validates the filter configuration without starting WinDivert.

```powershell
$env:UNI_VPN_LIVE_ZAPRET_DRY_RUN = '1'
flutter test test/zapret_package_test.dart --plain-name 'Pinned Winws accepts compiled exact hostname exclusions'
Remove-Item Env:UNI_VPN_LIVE_ZAPRET_DRY_RUN
```

## Live traffic logs

The ordinary Windows native smoke suite runs the viewer against the verified local Xray fixture when installed. It uses loopback networking and needs neither administrator rights nor a subscription.

Connect with a policy that has an explicit Direct rule, a Block rule, a VLESS exit, and a Zapret path. Open **Settings > Traffic logs > View live logs** and initiate a new connection matching each rule. Check that the destination and selected route appear, including **Zapret → Direct** for a matching Zapret path. The log label describes the selected policy path. Toggle **Show time** and verify the default is off and the enabled format is `[YYYY-MM-DD hh:mm]`. Clear the list and initiate another connection. Close and reopen the viewer and confirm that the previous entries are gone.

To automate the system-tunnel portion, set `UNI_VPN_LIVE_TRAFFIC_LOG_TEST=1` with the Zapret app-connect flags below. The test opens the viewer through Settings, sends new HTTPS requests to pinned probe addresses, and checks the observed destination and route for each result. It also checks the timestamp switch and that closing the viewer clears the history.

## Compare routing across Xray versions

Install the pinned fixture with `scripts/install-xray.ps1`. Run the same loopback contract with the pinned core and an already trusted comparison executable. The tests read the pinned GeoSite and GeoIP files for both runs so a dataset change cannot obscure a core difference.

```powershell
Remove-Item Env:UNI_VPN_XRAY_PATH -ErrorAction SilentlyContinue
flutter test test/xray_routing_integration_test.dart
$env:UNI_VPN_XRAY_PATH = 'C:\path\to\trusted\xray.exe'
try {
    flutter test test/xray_routing_integration_test.dart
} finally {
    Remove-Item Env:UNI_VPN_XRAY_PATH
}
```

Record both versions. The contract checks whether the generated TUN configuration passes Xray's validation, then sends loopback traffic to check route order, OR alternatives, category and IP matching, and selected inspector decisions. It also exercises process selectors and BitTorrent detection with local fixtures. Running an override with its own geodata, starting TUN, and reaching services through the VPS are separate checks.

## Automated IPv4 TUN check

Close Uni VPN, disconnect other VPNs, and open an administrator PowerShell in the repository. Use `scripts/install-xray.ps1` to install the pinned fixture under `runtime/xray` and provide the ignored `secrets/subscription-url.txt` fixture. The test copies the verified core into temporary app storage and checks the running process path. Clear `UNI_VPN_XRAY_PATH` before this run. Then run:

```powershell
$env:UNI_VPN_LIVE_TUN_TEST = '1'
flutter test integration_test/windows_live_tun_test.dart -d windows
Remove-Item Env:UNI_VPN_LIVE_TUN_TEST
```

The test checks the Windows token and the selected physical IPv4 route before starting the app's Xray backend. It uses the first VLESS + REALITY profile in the fixture and temporary configuration storage. In one connection, it verifies that the Direct path preserves the baseline public IPv4, the VLESS path changes its public IPv4, and the Block path prevents HTTPS to a destination that worked before the test. It then disconnects and verifies that the original route, public IPv4, and access to the blocked destination return. It reports comparisons without printing the addresses. Browser traffic, Discord voice, IPv6, and Zapret coexistence require separate checks.

The automated check also sends a UDP binding request to [Cloudflare's STUN service](https://developers.cloudflare.com/realtime/turn/#service-address-and-ports). It checks the Windows route for the exact IPv4 destination of the request, requires the reflected IPv4 to differ from the direct baseline while TUN is connected, and verifies that both the physical route and the baseline IPv4 return after disconnect. This checks UDP through TUN independently of any Discord account or session.

Set `UNI_VPN_LIVE_UDP_PROCESS_TEST=1` together with `UNI_VPN_LIVE_TUN_TEST=1` to replace the STUN destination IP rule with the Windows executable name of the native test runner. Keep Zapret disabled for the first comparison. The test requires a Proxy route decision for the exact UDP probe in addition to the reflected IPv4 comparison and route restoration. Clear both flags after the run. This isolates system TUN process matching from Discord's own voice negotiation.

The test also queries Windows for the selected route to a public IPv6 address before Connect, while connected, and after Disconnect. It requires `uni-vpn` during the connection and the original route state after Disconnect. The check sends no IPv6 traffic. A dual-stack host and IPv6-capable VPS are needed to verify forwarding and bypass behavior separately.

Set `UNI_VPN_LIVE_IPV6_EGRESS_TEST=1` to add an IPv6 HTTPS probe through VLESS. It resolves one AAAA record for [the ipify IPv6 endpoint](https://www.ipify.org/), keeps that destination fixed, and verifies that the public IPv6 is different while connected and that baseline behavior returns after disconnect. The result reports statuses without printing addresses.

Set `UNI_VPN_LIVE_DNS_TEST=1` to query both configured IPv4 resolvers with `nslookup` in UDP and TCP modes before Connect, while connected, and after Disconnect. This checks DNS reachability. When a managed UDP query falls through to Other with the Direct exit, the core uses TCP to the same resolver. Use the separate [physical-interface audit](#audit-plain-dns-on-a-physical-adapter) to observe packet egress.

### Compare IPv6 egress on the VPS

To compare the VPS path without TUN, disconnect Uni VPN, set `UNI_VPN_LIVE_TEST=1` and `UNI_VPN_LIVE_PROXY_IPV6_TEST=1`, and run `flutter test test/live_proxy_connectivity_test.dart`. The temporary loopback proxy checks IPv4 HTTPS first, then probes the ipify IPv6 hostname and the same Cloudflare HTTPS resolver through fixed IPv4 and IPv6 addresses. Curl uses a literal CONNECT destination and keeps TLS hostname validation enabled. Record the per-probe status. Clear the added variables after testing. [Cloudflare resolver endpoints](https://developers.cloudflare.com/1.1.1.1/infrastructure/network-operators/) [curl connection override](https://curl.se/docs/manpage.html#--connect-to)

If the IPv4 control passes and the fixed IPv6 destination fails through the loopback proxy, compare the same HTTPS endpoint directly from the Linux VPS, in the same network namespace as the Xray server. The following read-only probes bypass shell proxy settings, keep TLS hostname verification enabled, and discard the response body.

```sh
for address in 1.1.1.1 '[2606:4700:4700::1111]'; do
    printf '%s\n' "$address"
    curl --disable --noproxy '*' --max-time 12 --silent --show-error --fail \
        --connect-to "cloudflare-dns.com:443:$address:443" \
        --header 'accept: application/dns-json' --output /dev/null \
        --write-out 'HTTP %{http_code}\n' \
        'https://cloudflare-dns.com/dns-query?name=example.com&type=A'
    printf 'curl exit %s\n' "$?"
done
```

If direct IPv6 fails with a passing IPv4 control, check the VPS IPv6 uplink and egress policy before changing the Windows client. If both direct probes succeed while the loopback proxy fails on IPv6, inspect the server's effective VLESS routing and outbound. The two curl exit codes and HTTP statuses are enough to select the next check. Keep addresses assigned to the VPS, credentials, and server configuration out of shared results.

### Audit plain DNS on a physical adapter

Run from an administrator PowerShell on a test machine with a physical uplink and no other VPN. Put specific IP conditions for `1.1.1.1` and `8.8.8.8` before broader rules in a disposable Uni VPN policy, and route both through a working VLESS profile. Use the current portable package when validating the package. Confirm via the live log that the connected probe matches **Proxy**. Record the Windows build, app revision, and physical adapter type.

Use `Get-NetAdapter -Physical` and `pktmon list` to identify the matching PktMon component for the adapter. Its component ID can differ from the interface index. If several adapters are active, audit each egress adapter. Run `pktmon status` and `pktmon filter list` immediately before each sample. Both commands must succeed and show an idle monitor with no filters. Keep other PktMon sessions closed throughout the audit. `pktmon filter remove` clears the global filter list, including filters owned by other sessions. [PktMon components](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/pktmon-list) [PktMon filters](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/pktmon-filter)

Run one short sample per resolver and transport in each phase. Set `$component` to the selected numeric component ID before running the block. Change `$resolver` and `$transport` for the other samples.

```powershell
$resolver = '1.1.1.1'
$transport = 'UDP'
$mode = if ($transport -eq 'TCP') { '-vc' } else { '-novc' }
pktmon filter add UniVpnDnsProbe -i $resolver -t $transport -p 53
if ($LASTEXITCODE -ne 0) { throw 'Could not install the test filter.' }
try {
    pktmon start --capture --counters-only --comp $component --type flow
    if ($LASTEXITCODE -ne 0) { throw 'Could not start the test capture.' }
    try {
        Write-Host 'Counters before the DNS query'
        pktmon counters --type flow --zero
        if ($LASTEXITCODE -ne 0) { throw 'Could not read the initial counters.' }

        nslookup.exe $mode -type=A -timeout=3 -retry=1 example.com. $resolver
        $queryExitCode = $LASTEXITCODE

        Write-Host 'Counters after the DNS query'
        pktmon counters --type flow --zero
        if ($LASTEXITCODE -ne 0) { throw 'Could not read the final counters.' }
        if ($queryExitCode -ne 0) { throw 'The DNS query failed.' }
    } finally {
        pktmon stop
        if ($LASTEXITCODE -ne 0) { Write-Warning 'Could not stop the test capture.' }
    }
} finally {
    pktmon filter remove
    if ($LASTEXITCODE -ne 0) { Write-Warning 'Could not clear the test filter.' }
}
```

Compare transmitted packet counts on the same row for the selected physical component before and after the query. The `--zero` option displays zero-valued rows. If the expected row is missing in either snapshot, record the sample as inconclusive. Confirm that the query returned an A record. Record only the DNS answer status and the counter delta for each phase. Keep unrelated queries to these resolvers idle while sampling. After a cleanup warning, resolve it and confirm that the monitor is idle and the filter list is empty before continuing. [Counter-only capture](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/pktmon-start) [PktMon counters](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/pktmon-counters)

| Phase | Expected result for each resolver and transport |
| --- | --- |
| Disconnected baseline | DNS answer and positive transmit delta on the physical uplink. |
| Connected | DNS answer, Proxy decision, and zero transmit delta for matching port 53 traffic on audited physical adapters. |
| Disconnected again | DNS answer and positive transmit delta on the original physical uplink. |

A missing positive control, a failed answer, or an ambiguous counter makes the sample inconclusive. A positive connected delta identifies physical port 53 activity that needs attribution before calling it a leak. This audit covers the two IPv4 resolvers and transports named above. It does not cover IPv6, alternate resolvers, encrypted or multicast DNS, or a policy that intentionally sends DNS directly.

To run the same check with Zapret, install the pinned fixture using `scripts/install-zapret.ps1`, stop any existing Zapret process, and also set `UNI_VPN_LIVE_ZAPRET_TEST=1` in the administrator PowerShell. The test copies the verified fixture to temporary storage, starts the scoped `general.bat` strategy through the application adapter, and verifies that it stays active during the routing checks and stops at disconnect. It also checks that an unrelated Direct HTTPS destination remains reachable. Clear both environment variables when done. This confirms coexistence and cleanup. A service-level comparison is still needed to show a change in reachability caused by the strategy.

With TUN connected, the Zapret variant samples three times: before Zapret starts, while the strategy is active, and after Zapret stops. Each sample records whether scoped Direct preserves its baseline IPv4, VLESS uses a different IPv4 for HTTPS and UDP STUN, and unrelated Direct and the application's YouTube HTTPS probe succeed. The test checks the phase results after collecting all three samples. It does not print IP addresses. A single sample per phase does not prove sustained video playback or voice connectivity.

To compare a different strategy, also set `$env:UNI_VPN_LIVE_ZAPRET_STRATEGY = 'general (ALT).bat'`. The name must appear in the verified package. Separate phase results are printed as soon as each probe finishes, so a failing control later in the run cannot hide an earlier observation. Clear `UNI_VPN_LIVE_ZAPRET_STRATEGY` to return to the default strategy.

Set `UNI_VPN_LIVE_ZAPRET_PHYSICAL_INTERFACE=1` to constrain WinDivert to the physical interface selected before TUN starts. Clear the variable to compare with unbound capture. This comparison starts TUN before Zapret.

Set `UNI_VPN_LIVE_ZAPRET_APP_CONNECT=1` with `UNI_VPN_LIVE_ZAPRET_TEST=1` to exercise subscription import, graph editing, and the main power button in the native Windows test runner. The test imports the local fixture through Settings, uses the first imported VLESS profile in a temporary routing policy, and creates a Block path with a domain or IPv4 match through the graph editor. It keeps the HTTPS destination IP fixed across baseline, Block, and disconnect checks. It presses Connect, checks the displayed Connected state, and requires YouTube HTTPS, the Direct and VLESS controls, UDP STUN, and Block to pass. The same button must disconnect and restore the previous routes and egress. Use `general (ALT11).bat` for the local comparison and choose a working strategy on other networks. Playback, voice, and switching network adapters remain separate checks. Clear the added variables after the run.

The Block path uses two different HTTPS hosts and pinned IPv4 addresses. One probe matches only the domain condition. The other matches only the address condition. Both must work before Connect and after Disconnect, and both must fail while the path is active. The test also stops at preflight if the selected Windows IPv4 route is unavailable on a physical adapter.

Add `UNI_VPN_LIVE_CANCEL_CONNECT_TEST=1` to press the power button again after the app starts Xray and before it reports Connected. The test waits for Disconnected, verifies process exits and restoration of the physical route, then runs the normal Connect and Disconnect scenario. Clear the variable afterward.

Add `UNI_VPN_LIVE_ZAPRET_PROXY_EXIT_TEST=1` to route the explicit HTTPS probe through a Zapret node and the fixture's VLESS proxy. The test checks the actual Winws host list for the outer REALITY hostname and verifies proxy egress and network restoration. It logs the outcome without printing the hostname. Clear the variable afterward.

Add `UNI_VPN_LIVE_ZAPRET_SETTINGS_TEST=1` to drive **Test all strategies** with the selected strategy as its only candidate. The test confirms that Settings renders the baseline and both HTTPS outcomes, stops Zapret, and preserves the physical route before continuing to Connect. The one-candidate run exercises the UI and adapter without waiting for every strategy in the installed package. Clear the variable to skip this step.

Before the baseline, Settings requires a physical IPv4 route and no running Winws instance. If either check fails, Settings displays the reason and starts no HTTPS probes. Installing or selecting a release clears the displayed measurements from the previous run.

To check rollback with two real releases, keep the default 1.10.4 fixture and install the [official 1.10.3 release](https://github.com/Flowseal/zapret-discord-youtube/releases/tag/1.10.3) under a separate fixture root:

```powershell
.\scripts\install-zapret.ps1 -Version '1.10.3' -Sha256 '244314ae1c24538a0d751601da8e0c925c843371eec4456eb15f14c4fd6b7058' -DestinationRoot 'runtime/zapret-rollback'
$env:UNI_VPN_LIVE_ZAPRET_ROLLBACK_TEST = '1'
```

Run the elevated TUN check above with both Zapret app-connect flags and `general (ALT11).bat`. The test copies both packages into temporary app storage and supplies the older build's 1.10.3 pin to the test controller. It checks the active Winws executable's path during Connect and runs the usual mixed-routing and disconnect checks. Clear `UNI_VPN_LIVE_ZAPRET_ROLLBACK_TEST` afterward.

## Before starting

1. Disconnect other VPN clients. Confirm that the effective route is your normal network adapter, not `xray_tun` or another VPN adapter:

   ```powershell
   Find-NetRoute -RemoteIPAddress 1.1.1.1 | Select-Object InterfaceAlias,DestinationPrefix,NextHop
   ```

2. Record your baseline public IP privately, for comparison only:

   ```powershell
   curl.exe --disable --ipv4 --noproxy '*' --fail --max-time 15 https://api.ipify.org/
   ```

3. For the portable release gate, verify and extract the ZIP and open its `uni_vpn_client.exe`. For a development-only check, build with `flutter build windows --release` and use the runner in the build directory. Approve elevation if prompted. The application needs administrator rights to create the Windows TUN and routes. Keep the application window open during the test.

## Connect through the VPS

1. In **Settings**, install the verified Xray core if the button is offered. Import the private HTTPS subscription or a VLESS + REALITY link. Do not paste either into a bug report.
2. In **Routing**, note the active routing profile and use **Add routing profile** to create an empty profile for the test. Open **Default: direct**, choose **VLESS proxy**, select the intended VPS profile, and save.
3. On **Home**, press **Connect** once. Record whether the status becomes **Connected** or **Connection error**, and the exact error text if one appears.
4. If connected, check the effective route and DNS in another PowerShell window:

   ```powershell
   Find-NetRoute -RemoteIPAddress 1.1.1.1 | Select-Object InterfaceAlias,DestinationPrefix,NextHop
   Get-DnsClientServerAddress -InterfaceAlias uni-vpn -AddressFamily IPv4 | Select-Object -ExpandProperty ServerAddresses
   curl.exe --disable --ipv4 --noproxy '*' --fail --max-time 15 https://api.ipify.org/
   ```

   The effective route should use `uni-vpn`; its DNS list should contain `1.1.1.1` and `8.8.8.8`. The public IP should differ from the baseline and match the expected VPS exit. Do not publish the IP values.

## Disconnect and recover

1. Press **Disconnect** and wait for **Disconnected**.
2. Run the effective-route and public-IP commands again, plus this route check:

   ```powershell
   Get-NetRoute -InterfaceAlias uni-vpn -DestinationPrefix 0.0.0.0/0 -ErrorAction SilentlyContinue
   ```

   The effective route should return to the baseline adapter, the public IP should return to the baseline value, and the app-managed `uni-vpn` default route should be gone. The `uni-vpn` adapter may be absent after disconnect; that is expected.
3. Select the original profile in **Routing** and close the application normally. Report the status transitions, whether the route/DNS/IP checks matched, and any error text. If the network does not recover, report that immediately. Do not terminate an arbitrary `xray.exe` because another VPN client may use it.

This gate tests system routing with the selected VPS. Separate service checks cover Discord voice and YouTube playback.

Set `UNI_VPN_LIVE_REFERENCE_GRAPH_TEST=1` with the app-connect flags to include the production advertising category, the RU domain or IP path, and the Discord Zapret group in the temporary Windows graph. The Windows run checks the saved graph, startup, Discord HTTPS, mixed traffic, and rollback on disconnect. The separate local `flutter test test/xray_routing_integration_test.dart` verifies category match outcomes and priority against the pinned `geosite.dat` and `geoip.dat` using a loopback target.

## Forced-exit recovery

With the Flutter SDK, pinned Xray and Zapret fixtures, and the private test subscription available, close any other Uni VPN or Zapret instance and run `powershell -NoProfile -File scripts/test-windows-crash.ps1` from an administrator terminal. Use `-FlutterPath <path-to-flutter.bat>` if Flutter is outside `PATH`.

The supervisor waits for the Windows smoke to verify mixed traffic through the native test runner, confirms the exact runner and its two owned networking processes, then terminates that runner. It independently checks that the children exit and Windows restores the original IPv4 and IPv6 routes, physical DNS settings, and public IPv4. The Flutter log reports an interrupted test because the runner is terminated on purpose. Use the supervisor exit code for the crash result. It saves the local diagnostics under `test-results/`.

## Investigate a service that hangs while Connected

1. With the saved test policy and other VPN clients disconnected, connect this application. Open **Settings > View live logs > Filter routes > Xray events**. These are fixed summaries with counts and local observation times; raw logs and destinations are discarded.
2. Press **Clear logs**, then reproduce just the failing action (for example, join a Discord voice channel). Wait 30 seconds, return to the events, and record the messages, counts, and approximate test time. A screenshot of this section contains no captured endpoints or credentials.
3. Record the service's exact state, such as Connecting, RTC Connecting, or No Route. Disconnect the application when finished and check baseline route restoration as above.
4. If comparing with another client, use the same server/profile and service action. Record TUN versus system proxy, core version, and route mode. Success under system proxy alone does not prove that voice UDP used the proxy.

Events may come from background applications too. They are clues, not per-site attribution. No events does not establish a working connection; this feature cannot observe all failure modes. Keep policy and IPv6/flow settings unchanged until the comparison identifies a cause.

For a Discord voice comparison, establish the VPN under test first, fully quit Discord from its tray icon, reopen it, and join the same voice channel. Record the start time and whether voice reaches Connected. Repeat from a fresh Discord launch after switching VPN clients. This controls for an existing Discord gateway or voice session crossing the network switch. In local logs, separate a failure before Voice Hello from a server close after Hello and from a failure after Voice Ready. Discord can close an invalid existing voice session with code 4006. Voice UDP setup starts after Ready. Do not share raw logs, voice URLs, or session identifiers. [Discord voice protocol](https://docs.discord.com/developers/topics/voice-connections).

Run the local trace from the repository root after opening Discord. Join the channel when prompted, then remain in it for the observation window. Save or label the sanitized output separately for each VPN mode.

```powershell
./scripts/trace-discord-voice.ps1
```

To review an attempt already recorded, pass its local time window with `-Since 'YYYY-MM-DD HH:mm:ss'` and `-Until 'YYYY-MM-DD HH:mm:ss'`. The tool reads the tail of the current and rotated Discord renderer logs. It outputs recognized voice events and numeric close codes. It makes no network requests and requires no elevation. A UDP send line records Discord's own report. Confirm actual voice separately by speaking and receiving audio in the channel.

For a routing comparison, leave **Settings > View live logs** open in Uni VPN while joining the channel. Clear the buffer just before joining. Filter by the voice-server hostname or TCP port from the local Discord log to inspect control traffic. If Discord reaches the media stage, filter by its logged media IP and port to inspect the separate UDP route. Xray can report a recognized hostname or only an IP, so a hostname filter alone can miss a connection. Share the route labels and outcome without pasting the addresses.

Use **Filter routes** to show only the selected routing decision. Select **Direct** or **Proxy** for the unprocessed exits, or the matching Zapret chain if the route uses Zapret. Select **All routes** to compare both control and media traffic when they may have different exits. The destination and route filters can be used together.

For a developer-controlled core-version comparison, disconnect and close the application, then start it from an administrator PowerShell with `UNI_VPN_XRAY_PATH` set to the full path of an already trusted test core. This override affects that process only; it does not replace the installed pinned core. Keep the profile, flow, graph, and service action identical. A core without adjacent geodata cannot validate category rules; the basic no-category policy must be checked separately. Remove the environment variable after launch, disconnect/close after the test, and use an ordinary launch to return to the pinned core. The installed-version label describes the installed package and does not verify a developer override's version.
