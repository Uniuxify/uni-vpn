# Test evidence and release gates

## Deterministic checks

The native Windows power control was exercised with controlled Xray startup and cleanup futures and a memory Zapret adapter. The UI displayed Connecting while startup was pending and Disconnecting while cleanup was pending. Repeated Connect did not start a second backend. Disconnect waited for both components. Temporarily changing the Connecting label to Connected failed the native test at the expected state assertion. After restoration, static analysis and all four native Windows smoke cases passed. This test does not modify Windows networking.

The Windows TUN readiness check distinguishes a missing or down adapter, a missing IPv4 default route, a competing route for the DNS probe, missing expected DNS servers, and invalid snapshots. It checks the actual selected route for the probe, including more-specific routes. Temporarily accepting a different adapter let an invalid snapshot pass. Removing the retry for malformed snapshots propagated a format error before the ready state. Both tests passed after restoring the code. The full suite passed with 134 tests and five optional skips. An elevated live route check remains separate.

The Windows networking privilege preflight reads the native process token before starting Xray or Zapret or running a Zapret strategy test. The native smoke confirmed the standard-user result against an independent PowerShell token check. Inverting the Win32 flag made the test incorrectly allow networking and fail its expected error. Skipping the controller guard made the connection test reach Connected instead of Error. After restoring both, static analysis, 133 deterministic tests with five optional skips, and all three Windows smoke tests passed. A real elevated TUN start remains a separate check.

The native graph smoke on 2026-11-25 used the real Windows policy repository in a temporary directory. Creating a route, dragging its selector, reconnecting to Block, and opening a fresh controller all passed. The dragged position survived reload, dragging preserved the compiled Xray configuration, and reconnection changed it. Temporarily omitting the disk write on node movement failed the saved-position assertion. Restoring the write made both native test cases pass. The journey does not open TUN or read saved user credentials.

The Windows x64 release built from `38e98e9` on 2026-11-25. The development ZIP was extracted into a separate workspace directory. Its archive checksum, all 19 manifest file sizes and SHA-256 checksums, and the extracted file count matched. Both native Windows smoke cases also passed from the Flutter test runner: isolated credential storage and graph editing without networking. The Windows test runner is separate from the extracted release executable.

On 2026-11-25, the Zapret discovery adapter was checked against temporary installed-release directories. It skipped a newer release with a malformed marker and another with a missing WinDivert driver, then chose the newer verified release once all its required files were present. Temporarily omitting the driver check chose the incomplete release and failed the expected-version assertion. The restored full suite passed with 132 tests and five optional skips. The test checks package layout and version selection without running WinDivert.

On 2026-11-25, the Zapret installer regression ran the real PowerShell script with a synthetic ZIP and a local download stub. An injected failure during extraction left the prior release intact, removed staging files, and allowed a retry despite a simulated orphan staging directory. Temporarily extracting into the final directory failed with `Failed extraction published a version.` Restoring staging made the test pass. `flutter analyze` passed and `flutter test` passed with 131 tests and five optional skips. Live download and WinDivert startup remain separate checks.

### Installer process deadlines, 2026-11-25

Eight new tests exercise both Windows adapters with their real bundled script assets and isolated support directories, plus the shared process lifecycle. Adapter fixtures inject a stalled process rather than downloading or running a real installer; they verify termination, script removal, and preservation of an existing version marker. Real local PowerShell fixtures verify simultaneous stdout/stderr draining, preservation of exit code 7, deadline termination, absence of a delayed file write, and survival of an unrelated control process. No installed component, route, driver, or private fixture is changed.

Mutation evidence: removing the overlap guard launched twice instead of once; discarding a handle after failed cleanup allowed the next launch instead of raising an incomplete-cleanup error; skipping process cleanup on stream failure left the kill count at zero; rethrowing a launch exception exposed the synthetic private exception instead of the fixed error. Omitting script cleanup left the file present in both adapter tests. Not draining stderr blocked the real child until the runtime deadline. Omitting termination let the real fixture exit successfully and perform its delayed write; both the original file assertion and the strengthened nonzero-exit assertion failed in separate runs. All defects were restored. The first focused retry test also exposed a queued-exit observation race; observing that exit before deciding to signal fixed the redundant termination attempt.

`flutter analyze` passed and the full `flutter test` suite completed with 130 passed and five optional cases skipped. The existing diagnostic Windows executable was not rebuilt while the user compares cores. Live installation/download cancellation and interrupted archive recovery remain unrun release gates. See [ADR 0013](adr/0013-installer-process-deadlines.md).

### Zapret inline host scope, 2026-11-25

Four new compiler tests cover disjoint inline suffixes, intersections in both containment directions, DNS-label boundaries, mixed file/inline include lists, and unsupported selector syntax. The package contract now checks all 22 pinned strategies with a `discord.com`-only plan and verifies that the 21 strategies containing an inline media profile retain it for the complete Discord service group.

Mutation evidence: unconditionally adding a package inline domain made the disjoint-suffix and intersection tests fail and exposed the unwanted media domain in the package test. Leaving inline tokens untouched in mixed profiles made the no-inline assertion fail. Bypassing selector validation returned a wildcard selector instead of throwing and failed the syntax test. Returning no inline intersection made the package's selected-media preservation assertion fail. All defects were restored before the passing focused suite. An initial malformed validation mutation failed to compile and was not counted as evidence; the corrected mutation produced the expected assertion failure.

The scope fix does not prove packet-level behavior, Discord voice routing, or isolation of hostname-free Discord/STUN UDP profiles. Those remain release gates. The previously built diagnostic executable was intentionally not rebuilt or replaced while the user compares Xray cores.

After restoration, `flutter analyze` passed and `flutter test` completed with 122 passed and five optional cases skipped.

### Safe core diagnostics, 2026-11-25

The managed Xray output is now projected onto fixed categories in Settings. No captured text, endpoint, profile identifier, or subscription URL is retained in diagnostic entries. Collection survives Disconnect for inspection, resets at the next attempt, and ignores stale output from older attempts. See [ADR 0012](adr/0012-private-core-diagnostics.md).

All seven new tests passed after the following temporary defects were restored:

| Test / safeguard | Deliberate defect and observed failure |
| --- | --- |
| Known messages become fixed summaries | Classify connection refusal as an unknown warning; the expected category set lacked `connectionRefused`. |
| Bounded line framing and malformed input recovery | Remove the line-size limit; an oversized line incorrectly added a timeout category. |
| Independent streams and safe stream failures | Suppress the stream-failure event; the expected category set lacked `outputUnavailable`. |
| Bounded counters and batched updates | Remove the counter cap; the expected 999999 became 1000000. |
| New-attempt isolation | Accept an older reader's completed line after reset; the expected empty attempt contained a stale event. |
| Settings live updates and clearing without disconnect | Omit the controller subscription; the timeout summary with count 2 never appeared. |
| Real loopback Xray failure reporting | Restore warning-only logging; the expected refusal category was absent. Misclassifying refusal also made this real-process test fail. |

`flutter analyze` passed; the full deterministic `flutter test` suite passed with 118 tests and five optional cases skipped. `flutter build windows --release` passed. No native input or TUN change was made during this task: an existing elevated application window limited native UI automation. The new Settings section and live updates passed a widget journey; native display and TUN-time event capture remain manual gates. The real-process test uses only loopback, does not start TUN, and does not use the private fixture.

The URI-import identity regression creates a routed profile, imports the same address/user on another port, and confirms both profiles remain separate and existing routing references retain the original endpoint. Reimporting the second endpoint updates only its own stable ID. Removing port comparison made the expected two-profile assertion fail; source was restored.

Run `flutter test integration_test/app_smoke_test.dart -d windows` separately for a real Flutter Windows runner. It uses test-only prefixed Windows secure-storage keys and a temporary pointer file, then deletes only those keys. The encrypted round trip covers complete VLESS profile snapshots and a larger profile list. Its offline UI journey creates a route through Graph, verifies saved state and visible nodes, expands/Fits the canvas, and returns. No production repository is loaded and no network backend starts. A deliberate secure-write mismatch failed the native storage test; omitting policy persistence failed the UI test. Both restored tests passed on 2026-11-25. This does not simulate a crash during encryption or prove clean-machine installation or live TUN routing.

Credential snapshot tests use a fault-injected secure-store callback and a real pointer file. They cover legacy loading, partial writes, readback mismatch, failed pointer replacement, restart reads, and a non-secret pointer. Overwriting the active slot made the preserved-state load fail. Replacing the controller's snapshot commit with split profile/URL writes made the commit-failure regression test incorrectly succeed. Sources were restored. Actual Windows secure-storage durability and process-interruption behavior remain native gates.

Profile-operation concurrency tests hold a subscription HTTP response or profile repository write on a controlled future. They verify Connect stays disconnected, other state edits are rejected, success publishes the profile, and a network error releases the lock without profiles. Disabling saved-state lock acquisition made all three new busy-state assertions fail. Sources were restored. The delayed repository models the controller boundary; actual Windows credential-storage durability is a separate integration gate.

Subscription streaming tests inject body and cancellation errors containing a fake secret URL token and verify a sanitized error plus response cancellation. Another stream sends small chunks continuously and must stop at the total request deadline, not an inactivity deadline. Rethrowing body or cancellation errors failed redaction; resetting the deadline per chunk or removing the final whole-response deadline made the bounded test time out. The cancellation fixture exposed an automatic-cancellation error path; the implementation now uses an explicit subscription with controlled cancellation. Sources were restored. Invalid subscription content is reported without echoing downloaded connection data.

The real Xray routing test replaces the TUN inbound with a loopback HTTP proxy and uses static DNS hosts and synthetic category data; generated routing remains untouched. Explicit allow, broad block, domain+CIDR AND agreement/disagreement, geosite+geoip AND, and default block yield exactly three local HTTP requests. The first IP-removal mutation exposed a test gap caused by proxy connection reuse; requests now use separate clients/connections. Reintroducing `IPIfNonMatch` made domain+IP routing fail; removing IP conditions then incorrectly allowed the mismatching AND destination. Restored source passed. No external network or system routes are used. This uncovered a compiler bug that configuration-validation tests could not detect.

Geodata-loader integration tests write synthetic `.dat` files next to an injected Xray path, resolve geosite+geoip AND matching, and check uncertainty after missing/corrupt files. The Settings journey resolves a loaded category, shows the source note, and invalidates the preview after a policy change. Ignoring the category callback made the file-backed winner assertion and UI category-path assertion fail. Source was restored. Parsing runs in an isolate; no DNS request or network routing is performed by inspection.

Geodata decoding tests use small protobuf fixtures for domain forms, suffix boundaries, IPv4/IPv6 networks, malformed lengths/addresses, and explicitly unknown regex/reverse-match semantics. A local contract also parses the pinned real YouTube and RU datasets. Replacing positive matches with negative matches made all three tests fail; source was restored. The bounded reader follows [Xray v26.10.31's geodata schema](https://github.com/XTLS/Xray-core/blob/v26.10.31/common/geodata/geodat.proto). The reader was subsequently integrated into Settings through the geodata loader; missing data and unsupported matching semantics remain uncertain.

The native `instance_lock` CTest starts a holder process with an exclusive file handle, verifies a competing process receives a sharing violation, forcibly terminates the holder, and verifies successful reacquisition. Allowing shared access made it fail with `concurrent=0` instead of the expected rejection. Source was restored before rerunning all native tests. Same-user elevation transitions and two actual runner instances remain manual checks.

Policy-operation concurrency tests hold rule-data validation on a controlled future, verify other edits are rejected and Connect cannot start, then release it and inspect the saved result. Another test rejects writes during startup and verifies the lock releases after validation failure. Disabling lock acquisition or retaining it after failure made busy-state assertions fail. Code was restored before the full suite. This guards application-controller policy operations; it is not an inter-process filesystem lock.

Previous-policy tests persist two routing revisions, move nodes, reload from disk, and restore/swap revisions. UI tests cover cancellation and confirmed restoration; controller tests reject absent history, unavailable profiles, and active connections. Updating history on every layout write broke the saved-history assertion; saving the current policy instead of the previous one broke restoration assertions and dependency-rejection expectations. Sources were restored. A failed final replacement may leave a backup equal to the current revision; history is not a multi-file power-loss transaction.

The real-file repository contract uses an isolated directory through an injected application-support-directory provider. It verifies default startup, raw JSON and reloaded policy/coordinates, validation failure, a temporary-file obstruction, successful replacement, and rejection of corrupt JSON. Truncating the destination before writing the temporary file made the preserved-content assertion fail. Source was restored before the full suite. This does not simulate power loss or prove secure-storage recovery.

Native non-elevated startup on 2026-11-25 exposed `Set-Acl` requesting `SeSecurityPrivilege` when securing an existing directory. Replacing it with DACL persistence through `.NET Directory.SetAccessControl` restored startup without exposing credentials. The ACL contract now reapplies protection before independently inspecting permissions. An elevated unit process cannot reproduce the missing privilege reliably, so the original failing native launch and successful restored launch are the independent regression check.

The same native inspection exposed Zoom after Fit using the 3D matrix's Z scale of one instead of the smaller 2D scale. Zoom and drag deltas now use the canvas X scale. Reinstating `getMaxScaleOnAxis()` made the added Fit-then-Zoom width-ratio assertion fail. Native full-height navigation and Fit worked; live routing remained disconnected during inspection.

The diagnostics widget journey inspects a domain/IP pair against an AND rule, verifies its full conditions and processing chain, then changes the destination to select the default VLESS exit and verifies the named profile. It also checks the policy-preview disclaimer. Temporarily displaying a wrong profile name made the final profile assertion fail; source was restored. These diagnostics calculate saved policy, not observed packet paths.

IP parsing tests compare IPv4, compressed/full IPv6, and embedded IPv4 representations against Dart's platform `InternetAddress` bytes and reject malformed addresses. Inspector tests cover IPv6 `/33`, `/0`, `/128`, family separation, equivalent address spellings, and policy validation. Corrupting parsed low bytes and ignoring prefix lengths made both tests fail; source was restored. Live IPv6 TUN capture, DNS, and leak behavior remain unverified.

Native process lifetime tests run from Visual Studio Developer PowerShell: `cmake -S windows/tests -B build/native-tests -G "Visual Studio 17 2022" -A x64`, `cmake --build build/native-tests --config Release`, then `ctest --test-dir build/native-tests -C Release --output-on-failure`. Both normal-exit and forced-parent-termination tests passed on 2026-11-25. Setting the job limit to zero made both fail with `child_exited=0` and `control_alive=1`; restore and rerun passed. They create and terminate only their own sleeping child processes without network changes. Live runner/Xray/Zapret crash recovery still needs verification.

Rule-shadow diagnostics prove containment by a single earlier enabled path. Tests cover priority, disabled paths, suffix boundaries, IPv4 CIDRs, service groups, and AND requirements; the widget test checks the named warning without modifying saved policy. Temporarily returning no shadow results made both the containment test and visible-warning test fail. Changing every-condition containment to any-condition containment made the AND test fail. Sources were restored. This conservative check does not detect every partial overlap, collective coverage by several rules, or unknown geodata membership.

The Windows packaging contract creates a synthetic runner with extra unrelated files, packages and extracts it, verifies required binaries/notices and native-asset metadata, independently recomputes file and archive hashes, checks exclusion of unrelated files, and confirms overwrite refusal. Omitting the DLL-copy step made its required-file assertion fail; the script was restored before the full suite. This does not replace launching the real packaged app on a clean Windows machine.

Connection-monitor tests feed controlled ticks and probe results to verify consecutive failure counting, reset after success, one notification, no concurrent probes, and suppression of a pending third failure after stop. Temporarily starting/resetting the failure count at one triggered a premature notification. Removing the stopped-state guard independently made the late-completion test report a failure after disconnect. Both mutations were restored. Live periodic monitoring through the user's TUN still needs verification.

Process shutdown tests cover an unresponsive handle and termination of a real long-running PowerShell child that performs no network operations. Omitting `kill` failed the invocation assertion and real-child shutdown timeout. The controller cleanup test failed when an error was incorrectly reported as Disconnected. The Home retry test failed when its action was made inert. All mutations were restored. Xray and Zapret now retain their process handles until exit is confirmed and report shutdown timeouts; these checks do not establish route restoration or cleanup of processes orphaned by an application crash.

The expanded-graph widget journey opens Graph, expands it, verifies increased viewport height, checks 1.25× zoom geometry and its inverse, then returns to the path list. Forcing the expanded canvas to stay 190 pixels high made its height assertion fail. Source was restored before the full suite. The expanded view listens to the same controller as the main graph; it does not create a separate routing policy. Native inspection of this view remains required.

Pointer-based reconnection tests drag a path handle onto Block, check the saved exit, and repeat with Zapret to verify the visible error and unchanged Direct exit. Disabling the drag acceptance callback made both attempt-count assertions fail. A controller test saves layout while marked Connected, verifies unchanged traffic rules and status, and rejects exit changes; saving zero coordinates made its persistence assertion fail. Sources were restored before the full suite. The controller test does not start a real tunnel.

Reconnection tests check that only the selected exit changes, other paths and layout remain intact, and incompatible Zapret exits or missing proxy identities are rejected. The canvas UI test fits the graph, checks endpoint visibility, then selects a path handle and Block endpoint. Temporarily forcing the replacement exit to Direct made both domain and widget assertions fail. Restoring the source passed the focused tests. Pointer drag-and-drop is covered by the checks below; native keyboard/portrait checks remain required.

The routing canvas widget test performs pointer movement, saves the resulting coordinates, rebuilds the canvas from saved policy, checks screen positions, and taps the moved node to edit the intended path. Temporarily saving the original coordinates instead of the dragged coordinates made the position assertion fail; restoring the code passed. Shared exit rendering and the existing path-editor journeys are covered. Handle reconnection is covered by subsequent tests; native canvas smoke testing remains required.

Canvas presentation metadata tests cover JSON reload, preservation across policy edits, legacy policies without coordinates, and coordinate bounds. They compare generated Xray configuration before and after moving a node. On 2026-11-25, temporarily omitting serialized positions made the reload assertion fail; accepting a negative loaded Y coordinate made the bounds assertion fail. Both defects were restored. This tests the persistence model; interactive canvas UI verification remains required.

Run `flutter analyze` and `flutter test`. The latter covers VLESS parsing, policy validation, route precedence, Xray configuration generation, subscription handling, the main UI journey, and an Xray configuration contract when the pinned executable is installed.

On 2026-11-22, each of the following test cases was run after a temporary source mutation and again after restoring the source. Every mutated run failed and every restored run passed:

| Test | Temporary defect |
| --- | --- |
| VLESS import keeps REALITY connection fields | Ignore the URI display name. |
| Graph rejects Zapret chained into VLESS | Disable the Zapret/direct compatibility check. |
| Graph rejects a processor after the exit | Disable the node-order check. |
| Xray rules preserve priority and domain plus IP AND matching | Reverse rule priority ordering. |
| Subscription accepts plain and base64 VLESS lists | Disable base64 decoding. |
| Subscription URL requires HTTPS and no embedded credentials | Permit non-HTTPS URLs. |
| Controller preserves profile identity on refresh | Replace a stable profile ID. |
| Subscription fetch rejects redirects | Allow a redirect response into the parser. |
| Subscription network errors do not disclose a secret URL | Place a secret token in the displayed error. |
| Main screen, graph editor, and saved path share one policy | Change the active path label. |
| Pinned Xray accepts generated configuration | Substitute an invalid TUN protocol. |
| Private subscription provides a usable configuration | Substitute an invalid TUN protocol and run the opt-in live test. |
| Health probe is local and uses VLESS | Route the probe through direct instead of the proxy. |
| Health probe rejects a policy without VLESS | Change the validation error type. |
| Pinned Xray accepts the health probe configuration | Substitute an invalid HTTP inbound protocol. |
| Official Zapret release metadata yields a pinned digest | Replace the parsed SHA-256 digest. |
| Zapret release rejects missing checksum and unsafe version | Disable version validation. |
| Settings checks and installs a verified Zapret release | Change the installed-version status label. |
| Zapret manager reads only the official release API | Redirect the request to another host. |
| Zapret manager does not follow a release redirect | Admit HTTP 302 as success. |
| Zapret plan includes only enabled suffix routes | Include disabled graph paths. |
| Zapret plan rejects selectors that cannot be isolated | Accept an exact-domain selector. |
| Zapret strategy removes broad IP sets | Keep a group with a hostlist and IP set. The original fixture did not expose this defect; it was strengthened. |
| Zapret strategy excludes Discord-only filters for YouTube | Keep unrelated filter groups. |
| All pinned Zapret strategies compile to scoped arguments | Leave `%BIN%` unexpanded. |
| Connection starts and stops selected Zapret domains | Skip Zapret plan creation. |
| Failed Xray start stops Zapret | Omit the Zapret rollback call. |
| Window exit stops app-managed processes | Omit the disconnect call. |
| Unsupported Zapret selector does not replace saved policy | Omit Zapret validation before saving. |
| Route inspector honors priority and suffix boundaries | Reverse rule priority ordering. |
| Route inspector requires domain and IP | Invert CIDR membership. |
| Route inspector marks geosite rules uncertain | Treat a geosite match as a definite miss. |
| Route diagnostics show the selected policy path | Change the displayed priority label. |
| Moving a path swaps adjacent priorities and preserves IDs | Keep the moved path's old priority; the expected priority assertion failed. |
| Path actions reorder and delete the persisted graph | Keep only the deleted path; the saved path ID assertion failed. |
| Editing a disabled path keeps it disabled | Force the edited path to enabled; the saved enabled-state assertion failed. |
| Default VLESS exit uses the selected profile | Route the default through the first profile instead; the outbound tag assertion failed. |
| Default exit changes through the graph editor | Force the saved exit to direct; the persisted exit assertion failed. |
| Default VLESS route saves the chosen profile | Save the first profile after selecting the second; the persisted profile ID assertion failed. |
| Saving a missing default proxy preserves the working policy | Skip Xray configuration validation before saving; the expected failure did not occur. |
| Unexpected Xray exit clears connected status and stops Zapret | Skip Zapret cleanup on the exit event; the cleanup count assertion failed. |
| Health probe checks the selected default VLESS profile | Ignore the default VLESS tag and check the first outbound; the expected tag assertion failed. |
| Settings installs verified Xray without a terminal | Force the controller to report installation as absent after the installer returns; the installed-state assertion failed. |
| Private VLESS profile reaches HTTPS through the VPS | Replace the generated VLESS server address with loopback; the HTTPS handshake failed. Restoring the address made the test pass. |
| Unexpected Zapret exit clears connected status and stops Xray | Ignore the exit event after connecting; the test timed out waiting for cleanup. |
| Zapret exit during Xray startup rolls back both processes | Skip the pending component-failure check; the app incorrectly reported connected. |
| Cancel stops after the current strategy | Ignore the stop request; the second strategy ran and the result count assertion failed. |
| Failing strategy is stopped before the next one | Omit per-strategy cleanup; the stop count assertion failed. |
| All strategies are isolated and the best improvement is recommended | Return no recommendation despite a successful second strategy; the selected name assertion failed. |
| No strategy is selected when baseline already reaches both services | Treat the direct baseline as having zero successes; the test incorrectly recommended a strategy. |
| Strategy test selects an observed improvement and saves it | Omit persistence of the recommendation; the stored strategy assertion failed. |
| Settings tests strategies and shows the chosen result | Disable the test button; the result did not appear in the UI. |
| Cancelled strategy run never applies a partial recommendation | Ignore the cancellation flag while saving; the applied-state assertion failed. |
| Partial improvement is reported without automatic selection | Allow a strategy that reaches only one service to be recommended; the test incorrectly selected it. |
| Temporary Xray configuration is removed after successful startup | Skip the final file deletion; the file-existence assertion failed. |
| Temporary configuration is removed on startup failure | Skip the final file deletion; the file-existence assertion failed. |
| Stale configuration is removed when the app opens again | Disable stale-file removal; the file-existence assertion failed. |
| Application initialization prepares backend cleanup | Omit the backend preparation call; the invocation count assertion failed. |

These twenty-five mutations were checked on 2026-11-23 and 2026-11-24. Each source change was restored before the focused tests were rerun.

On 2026-11-24, the service-group tests were also checked with temporary defects. Replacing `youtube.com` in the catalog made the Xray rule assertion fail. Replacing `discord.com` made both the route-inspector membership assertion and Zapret hostlist assertion fail. Ignoring the selected group in the graph editor made the widget test persist Discord instead of YouTube. All defects were restored before the final suite.

The geodata validation tests use the pinned Xray executable without starting TUN. Known `geosite:category-ru` and `geoip:ru` passed; an unknown geosite category was rejected. Temporarily accepting Xray's nonzero exit code made the unknown-category test fail. Temporarily skipping validation before `savePolicy` made the saved-policy protection test fail. Both changes were restored.

On 2026-11-25, the direct-only health probe was exercised through a real local Xray HTTP inbound with TUN removed. It completed against a loopback target without using a VPS. Changing the target from `127.0.0.1` to `127.0.0.2` made the test fail; replacing the proxy setting with `DIRECT` made the missing-proxy assertion fail. The no-VLESS outbound selector test failed when its direct fallback was removed. The Windows TUN configuration test failed when `dns` was removed from the WFP leak controls. The TUN readiness test failed when its DNS requirement was removed. An optional read-only check of an already active `xray_tun` adapter passed; forcing the reported best-route interface to a wrong name made that check fail. All temporary defects were restored.

In PowerShell, set `$env:UNI_VPN_TUN_READONLY_ADAPTER = '<adapter name>'`, then run `flutter test test/tun_readiness_test.dart` to check an already active adapter without changing routes. The normal test suite skips that optional case. A live `uni-vpn` TUN start, DNS leak check, disconnect restoration, and Zapret coexistence test are still required.

The Windows ACL test creates a disposable directory under the user's AppData folder, deliberately grants Everyone read access, and checks that the app removes that grant before writing a test configuration. It verifies the directory and file ACLs independently through `Get-Acl`, and confirms that an old configuration is removed. Adding Everyone to the app's ACL made the identity assertion fail; skipping legacy cleanup made the stale-file assertion fail. Both defects were restored. The test contains no user credential.

Manual profile tests on 2026-11-24 cover field validation, repository persistence through the controller, editing without changing a profile ID, rejecting deletion while a default or explicit route uses that ID, and creation/edit/deletion through Settings. Temporarily omitting URI-fragment decoding made the manual-field test fail on `Home VPS`; the UI test had also exposed this encoding defect before it was fixed. Disabling the route-reference guard made the controller test fail, passing a wrong name from the form made the UI creation test fail, and disabling the Delete button made the UI deletion test fail. All temporary defects were restored.

## Optional live gate

On 2026-11-25, the elevated Windows TUN smoke also passed with the pinned Zapret 1.10.4 `general.bat` strategy active on one HTTPS suffix. The test verified scoped Direct HTTPS, unrelated Direct HTTPS, VLESS HTTPS and UDP, and Block during the same TUN session. It confirmed the Zapret process stayed active during the checks and stopped during cleanup. A separate Windows query confirmed the physical route was restored and no Uni VPN or Zapret test process or active Uni VPN adapter remained. This live run checks process coexistence, not packet modification or improved service reachability. The ten isolated strategy-scope and pinned-package contract tests and static analysis also passed. The elevated live test was not mutated because deliberately breaking cleanup would affect the user's network. Existing strategy compiler mutations and independent process and route observations provide separate checks.

The Windows TUN smoke also passed a system UDP STUN check on 2026-11-25. A public STUN binding request over the explicit VLESS IP path returned a different mapped IPv4 from the direct baseline. The HTTP route and disconnect assertions passed in the same run. This does not establish that Discord voice works. The deterministic STUN fixture checks transaction matching, packet and attribute bounds, and IPv4 mapping. Temporarily omitting XOR decoding made the expected IPv4 assertion fail. The restored suite passed with 135 tests and five optional skips and static analysis passed.

The expanded Windows TUN smoke passed on 2026-11-25 with Direct, VLESS, and Block paths active together. Direct preserved its baseline public IPv4, VLESS had a different public IPv4, and the blocked HTTPS target worked before and after the test but failed while connected. The original physical route and baseline IPv4 returned after disconnect. A separate Windows query confirmed the selected route was physical and neither the Uni VPN adapter nor its process was active. The live test used real system routes, so mutation coverage for routing precedence is exercised in the isolated Xray integration suite instead of changing routes under the user's session.

The opt-in [Windows IPv4 TUN smoke](WINDOWS_SMOKE.md#automated-ipv4-tun-check) drives the production Xray backend using temporary support storage. It skipped with the flag absent and failed at the administrator check when enabled under a standard token. After the user approved elevation, it passed on 2026-11-25. The backend reached TUN readiness, direct system HTTPS used a different public IPv4 while connected, and the original physical route and public IPv4 returned after disconnect. An independent read-only Windows query after test exit confirmed the selected route was physical, the Uni VPN adapter was not active, and the Uni VPN process had exited. The other Xray process was owned by v2rayN. No scenario was deliberately run with broken live cleanup, since that would change the user's actual Windows network. Discord voice, IPv6, DNS leak behavior, and Zapret coexistence remain separate checks.

On 2026-11-25, the user authorized a new live proxy check while v2rayN's TUN remained active with ChatGPT-only proxy routing. All four tests passed: private subscription, HTTPS over the app-generated VLESS + REALITY outbound, UDP DNS, and UDP STUN. A separate check verified that IPv4 HTTPS through our loopback proxy had a different public exit from the baseline request. Addresses and credentials were omitted. This verifies the independently launched VLESS outbound on the current system network. The app's own system TUN and Discord voice were not exercised in this run.

Set `UNI_VPN_LIVE_TEST=1` and provide `secrets/subscription-url.txt` to fetch a real subscription and ask the pinned Xray executable to validate the resulting configuration. The URL and profile content must not appear in test output. This gate passed locally on 2026-11-22. Substituting an invalid TUN protocol made the live test fail; restoring it made the test pass again.

`test/live_proxy_connectivity_test.dart` is another opt-in gate. It starts the pinned Xray core with a local HTTP proxy and the imported VLESS + REALITY profile, then completes an HTTPS request through that proxy. This passed on 2026-11-23. Replacing the VLESS server address with loopback made it fail with a handshake error; restoring it passed. The user reran both opt-in subscription and proxy tests on 2026-11-24 with the other VPN off and reported `+2: All tests passed!`. This supports direct VLESS connectivity to the user's VPS. The test does not start TUN or modify system routes.

`test/live_udp_connectivity_test.dart` uses the same opt-in flag and private fixture. It replaces TUN capture with a loopback-only UDP forwarder, retains the compiled VLESS outbound/default route, and verifies DNS answers from `1.1.1.1:53` and a successful matching STUN binding response from [Cloudflare's public STUN service](https://developers.cloudflare.com/realtime/turn/) on port 3478. Credentials are written only after restricting the temporary directory ACL and are deleted after the test; core logs and public mapping addresses are not printed. Both cases passed on 2026-11-25. Temporarily compiling the default exit as Block caused both to fail with `TimeoutException`; restoring the compiler made both pass. These checks do not create adapters, change system routing, establish Discord voice compatibility, or prove independence from an already active VPN.

```powershell
$env:UNI_VPN_LIVE_TEST = '1'
flutter test test/live_udp_connectivity_test.dart
Remove-Item Env:UNI_VPN_LIVE_TEST
```

## Gates still required for Version 1

The user reported that Discord voice also failed when launching Uni VPN with the v2rayN Xray executable through the developer override. Earlier attempts repeatedly logged generic WebSocket failures. In the later 22:50–22:51 window, some attempts on TCP/2087 received a Voice Hello and were then closed with code 4006. The same voice hostname later reached Ready and RTC_CONNECTED. The user confirmed that the successful connection was through v2rayN. [Discord documents 4006 as an invalid voice session](https://docs.discord.com/developers/topics/opcodes-and-status-codes#voice-close-event-codes). The log alone does not label the active VPN for the failed attempts or identify the cause of the original WebSocket errors. Compare fresh Discord sessions after each tunnel is established and correlate the exact attempt time before attributing either failure to a routing change. Hostnames, session identifiers, and raw logs are omitted.

Both current configurations use `routeOnly: true` and advertise the same IPv4 DNS server addresses on the TUN adapter. v2rayN explicitly routes TUN requests on port 53 to its DNS outbound and has its own resolver rules. Uni VPN has no dedicated TUN port-53 rule and uses the saved policy for those packets. DNS handling and IPv6 capture therefore remain real differences. Neither has been isolated as a cause. The cached resolver data did not provide usable address evidence for the logged comparison.

Further user comparison on 2026-11-25: changing the client flow to `xtls-rprx-vision-udp443` removed the recorded UDP/443 rejections but did not restore Discord voice. The follow-up Discord log still showed voice WebSocket reconnect errors. A read-only system check found the manual proxy disabled, no automatic proxy URL, and no Discord TCP attempts to the stopped local proxy at observation time. This does not establish earlier cached proxy behavior.

The user also reported YouTube working here but failing in v2rayN. The current saved configurations differ: v2rayN has a `geosite:youtube` rule to Direct; this application's policy has no enabled explicit paths and defaults to VLESS. Effective traffic still needs observation, but comparing clients without controlling routing cannot isolate a core regression.

The existing local v2rayN Xray 26.10.21 accepted a synthetic generated default-VLESS/TUN configuration with both Vision flow variants using `run -test`, without starting TUN. The broader category fixture initially failed because that executable's directory lacks `geosite.dat`; category compatibility was not established. A manual core-version comparison can use the existing `UNI_VPN_XRAY_PATH` developer override while keeping the application's no-category policy unchanged. No core, profile, route, or release executable was changed during these checks.

On 2026-11-25, the user reported a successful elevated Windows IPv4 TUN check with the other VPN off: the effective default route moved to `uni-vpn`, the adapter advertised the configured DNS servers, the public exit changed to the VPS, and websites and YouTube playback worked. Disconnect removed the adapter/default route and restored the baseline route and public exit. An absent-adapter DNS query after disconnect is expected. This is user-reported evidence, not an automated DNS-leak or crash-recovery check.

Discord voice remains a known failing gate: it stays at Connecting through this client, while the user reports success through v2rayN with the same server in both TUN and system-proxy modes. Read-only comparison found Xray 26.10.21 and IPv4-only TUN in the local v2rayN configuration, versus pinned 26.10.31 and dual-stack capture here. These differences are hypotheses, not established causes; system-proxy success does not establish which path carried voice UDP.

The existing local Discord WebRTC log also contains repeated voice-control WebSocket errors while the RTC connection is still CONNECTING. The user confirmed these records correspond to the failing test. With separate explicit permission, a one-off unauthenticated WebSocket handshake to the recorded voice server passed through the generated local HTTP/VLESS proxy. The probe did not create TUN, identify a Discord user, or join a voice channel. The follow-up system DNS lookup of that voice host returned IPv4 addresses and no IPv6 address; this does not establish what Discord resolved during the earlier failure. These checks establish reachability in that test environment, not working voice or the cause of the TUN failure. Do not treat this as a confirmed UDP-only failure or change IPv6/flow settings without a controlled comparison. No Discord tokens, connection identifiers, voice endpoints, or raw logs are retained in tracked files.

After adding the two opt-in UDP cases, `flutter analyze` passed and `flutter test` completed with 111 passed and five optional cases skipped. Both live UDP cases also passed separately. Application behavior and the release executable were unchanged during this diagnostic task.

- Native verification on 2026-11-25 confirmed ordinary startup with the corrected ACL helper, full-height Graph navigation, Fit showing Direct/Block/proxy endpoints, and corrected Zoom after Fit retaining visible nodes. The test remained Disconnected and did not change saved rules or node positions. Native path editing, reconnection, keyboard accessibility, and real traffic tests remain required.
- The Windows GitHub Actions workflow is configured but has no hosted result because no Git remote is configured. YAML parsing, PowerShell block syntax, and locked dependency resolution were checked locally on 2026-11-25. Existing local analysis/test/build results support the individual commands; hosted Visual Studio/ATL availability still needs an actual run.
- On 2026-11-25, `scripts/package-windows.ps1` packaged the current native runner into ignored `artifacts/uni-vpn-client-0.1.0+1-windows-x64-dev.zip` with a file manifest and archive checksum. This is an unsigned preview, not a released installer. Extracted-app smoke testing, clean-machine runtime prerequisites, source licensing, signing, and final distribution checks remain required.
- On 2026-11-25, the release executable was opened in its native 447 × 674 portrait window. Home and Graph navigation worked, and Fit brought the PC, Direct, Block, and imported proxy endpoint into view without starting a tunnel. Endpoint labels were too dim because they inherited disabled-button colors; an explicit foreground color was added. Fit still makes labels small and the initial view hides exits to the right. An expanded graph view and zoom buttons were subsequently added; native pointer/keyboard editing checks for that view remain required. This inspection did not verify route execution or modify the saved traffic policy.
- The refactored Xray installer downloaded the official pinned archive into an ignored, isolated folder, verified its SHA-256, installed the required executable and geodata, and returned successfully on a second run on 2026-11-23. The Settings button is covered by a widget test; an installed-app UI download still needs a smoke test.
- Build the native Windows runner with the Visual Studio C++ workload and ATL component. This passed on 2026-11-23 after ATL installation. The executable launched, displayed the home/settings/graph screens, fetched the official Zapret release version, and closed normally. After the window change, the native window measured 447 × 674 pixels, with the UI filling its width and the path editor contained within it.
- Run the [Windows system tunnel smoke test](WINDOWS_SMOKE.md) and verify connection, disconnection, route and public-IP restoration with the user's VPS. DNS leak behavior and abnormal-exit recovery need separate checks.
- Verify Zapret strategy behavior, Discord voice/UDP, and YouTube access with and without Xray TUN active.
- Exercise the installed application through its UI in a Windows smoke test.
