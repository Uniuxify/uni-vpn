# Uni VPN Client

Windows-first, open-source VPN client with a visual routing policy. The first implementation uses Flutter for a phone-width interface and Xray-core for VLESS + REALITY and TUN routing. Android, WARP, and the local assistant are later phases. The product requirements are in [docs/PRODUCT_SPEC.md](docs/PRODUCT_SPEC.md).

## Current state

The Flutter application can import a VLESS + REALITY link or an HTTPS subscription, save routing paths as a graph, and compile them to a pinned Xray configuration. The Windows backend starts Xray, checks an active VLESS outbound through a local HTTP proxy or a direct-only policy against a local target, and checks the app TUN route and DNS before reporting a successful connection. An unexpected Xray or Zapret exit changes the app status to an error and stops the other managed process. The settings screen checks the official Zapret release, verifies its ZIP by SHA-256, and offers its strategies. It can test installed strategies sequentially using app-owned Winws processes and direct HTTPS probes for Discord and YouTube, then select a strategy only if both services respond and the result improves on a direct baseline. These probes do not cover Discord voice or YouTube playback, and another active VPN can distort results. Zapret paths accept one domain suffix or a built-in service group selector; the app derives a selected-domain hostlist and starts only its own `winws.exe` process. Built-in Discord and YouTube groups use a bounded set of domain suffixes from the pinned Flowseal 1.10.4 lists. They do not guarantee coverage of every service endpoint; update the app to change these lists. A route inspector handles explicit domains, these groups, and IPv4/IPv6 rules while marking geosite/geoip outcomes uncertain. This is an **incomplete development build**: native Zapret/TUN coexistence verification, full geodata route inspection, release packaging, and a full Windows smoke test remain to be implemented. Do not rely on the current connection indicator as proof that all traffic is protected.

## Development setup

While connected, a monitor samples connection health every 30 seconds without overlapping checks. Three consecutive failures trigger an error and managed-component cleanup; a successful check resets the counter. VLESS checks request `https://www.gstatic.com/generate_204` through the health-selected proxy profile. Direct-only checks use a loopback target through Xray and do not prove Internet access. Both modes also verify the app's IPv4 TUN route and configured DNS. These samples do not establish that every route, proxy profile, IPv6 connection, or application is working. Disconnect stops monitoring and ignores late results.

1. Install Flutter 3.50.1 or a compatible Flutter release with Dart 3.14.
2. Install Visual Studio Build Tools 2022 with **Desktop development with C++**, including MSVC, CMake tools, a Windows SDK, and **C++ ATL for latest v143 build tools**. The secure storage plugin needs ATL. The native release build passed with these components on 2026-11-23.
3. Run `flutter pub get`.
4. Run `flutter run -d windows` once `flutter doctor -v` reports the Windows toolchain ready. In Settings, use **Install verified Xray core** to download the pinned release and verify its SHA-256. Developers may instead run `powershell -ExecutionPolicy Bypass -File scripts/install-xray.ps1` into ignored `runtime/`.

The app uses its verified Xray installation in the application support directory. For development, it also accepts `UNI_VPN_XRAY_PATH` or `runtime/xray/v26.10.31/xray.exe` relative to the working directory. The current TUN setup may require administrator rights. Native connection behavior has not yet passed a real Windows smoke test; follow [the Windows system tunnel smoke procedure](docs/WINDOWS_SMOKE.md) to verify it.

Saving a `geosite` or `geoip` path checks its category against the selected Xray executable and its installed data files. Install the verified core before adding these rules. This check does not change system routing or establish that a category contains a particular destination.

Settings can add or edit VLESS + REALITY fields without a link and delete profiles that no route uses. Profiles remain in Windows secure storage. Refreshing a subscription can overwrite manual edits to a profile with the same endpoint and user ID; review such profiles after refreshing.

## Verification

The Graph path list warns when a single earlier enabled rule provably covers every match of a later rule. This supports explicit domains, suffixes, bounded service groups, IPv4 networks, and identical conditions. No warning does not prove absence of overlap: category membership, partial overlaps, and coverage by combinations of rules are not fully analyzed. Warnings never reorder or disable saved paths.

The [Windows CI workflow](docs/CI.md) uses a pinned Flutter revision and runs analysis, tests, native build, and preview packaging. Its first hosted execution is still pending.

After building Windows, run `powershell -NoProfile -File scripts/package-windows.ps1`. It creates a development ZIP, a SHA-256 sidecar, and a per-file manifest under ignored `artifacts/`. Existing output is not overwritten. Use `-OutputDirectory <empty directory>` for another package. See [portable preview instructions](docs/PORTABLE_WINDOWS.md). The archive is unsigned and release gates and source-license selection are still pending.

Run `flutter analyze`, `flutter test`, and `flutter build windows --release`. The pinned Xray and Zapret package contract tests run if their verified local binaries are installed. The private subscription checks are opt-in: put the user-supplied URL in ignored `secrets/subscription-url.txt`, set `UNI_VPN_LIVE_TEST=1`, and run `flutter test test/live_subscription_test.dart test/live_proxy_connectivity_test.dart`. The first test checks that Xray accepts a generated configuration. The second starts a local HTTP proxy, sends an HTTPS request through the imported VLESS profile, and stops the process. It does not change system routing. If another VPN is active, the VLESS connection may traverse that VPN; these tests do not validate TUN mode or traffic routing across the whole machine.

Tests for new behavior use a temporary source mutation to verify that the relevant assertion fails, followed by restoration and a passing rerun. Test evidence and remaining release gates are tracked in [docs/TESTING.md](docs/TESTING.md).

## Security and components

The Windows runner binds its process tree to a Job Object before starting Flutter, so Windows terminates job descendants when the runner exits or is forcibly terminated. Startup fails visibly if ownership protection cannot be established. Native tests cover ordinary child processes; recovery of real TUN routes and WinDivert state after a crash still needs a live release check. Closing the app also terminates descendant installer helpers and may leave interrupted staging directories. See [ADR 0007](docs/adr/0007-windows-process-lifetime.md).

The subscription URL and VLESS profiles use `flutter_secure_storage`; routing policy is stored in the application support directory. Xray requires a temporary JSON configuration containing connection credentials during startup. The app removes it after the startup health check or on failure, and removes any stale copy when launched again. The file is written only inside a directory whose Windows ACL grants access to the current user, SYSTEM, and Administrators. A crash during startup can leave the file until the next launch. Cleanup of orphaned network processes is still required. Never commit or log subscription URLs or generated configs.

Xray-core v26.10.31 is pinned by SHA-256 in `scripts/install-xray.ps1`. It is licensed under [MPL 2.0](https://github.com/XTLS/Xray-core/blob/main/LICENSE). Zapret downloads come from the official [Flowseal release](https://github.com/Flowseal/zapret-discord-youtube/releases); the app reads the release SHA-256 digest from the official GitHub API and verifies the downloaded ZIP. Installed versions are kept side by side. The Flowseal package uses [MIT terms for Zapret and LGPLv3 or GPLv2 terms for WinDivert](https://github.com/Flowseal/zapret-discord-youtube/blob/main/LICENSE.txt).
