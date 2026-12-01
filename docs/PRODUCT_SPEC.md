# Product Specification

Status: Revised routing profiles and graph requirements, 2026-11-26.

## 1. Purpose

Build an open-source Windows desktop client that makes traffic routing understandable and easy to edit. The primary proxy connection is a user-owned VPS using VLESS + REALITY. Users construct a typed graph of traffic sources, destination selectors, local processing, and exits. The application translates that graph into an executable policy and shows the effective path for a destination. It must work without routine command-line interaction.

## 2. Scope and milestones

### Version 1: Windows

1. Import a VLESS + REALITY URI or enter the profile fields manually. Store sensitive fields securely. Connect and disconnect through Xray-core.
2. Capture application traffic in a Windows system-wide mode and apply domain and IP routing rules. Provide clear status and failure recovery.
3. Build and edit routing paths in a visual graph. Provide an accessible list/editor for the same paths and show the effective path for a selected destination.
4. Support selectors for exact domains, domain suffixes, IPs, CIDRs, named service groups, `geosite` categories, `geoip` categories, sniffed protocols, and Windows process names. A selector matches any one of its conditions.
5. Support `direct`, `block`, and `vless_proxy` exits and reusable Zapret processing nodes. Each Zapret node can lead to Direct or a named VLESS proxy. The UI distinguishes selectors, processors, and exits.
6. Install, start, stop, and test the pinned Windows Zapret package from its official release source. Keep other installed versions available for older application builds.
7. Provide diagnostics and automated tests for the core journeys, including a release smoke test on Windows.
8. Use a phone-first interface on Windows. The main screen centers one prominent connection control that starts, cancels startup, and stops the configured routing system as a whole.
9. Save multiple named routing profiles. Each has its own graph, positions, and Other exit. Keep proxy connection profiles and credentials shared.

### Android milestone

- Reuse the Flutter design, Home, Routing, and Settings, the saved policy format, and the typed graph. Store imported VLESS + REALITY profiles and subscription credentials using Android secure storage.
- Establish system routing with Android's `VpnService` after user consent. Wait for Android to report both the app's IPv4 and IPv6 default routes before marking the tunnel Connected. Keep the tunnel in a foreground service, protect Xray's outbound sockets from recapture, and release the interface when disconnected or permission is revoked.
- Support Direct, Block, and VLESS + REALITY exits. Support domain, IP, GeoSite, and GeoIP selectors. Validate categories with the embedded core, use the same bundled geodata for route inspection, and expose observed routes through diagnostics. Windows process-name selectors are unavailable in the initial Android milestone.
- Verify permission grant and denial, cancellation, traffic through all exits, disconnect cleanup, and reconnection on a real Android device.

### Later phases

- Zapret on Android.
- A LAN companion mode: Android sends selected traffic to an authenticated proxy on the Windows machine, which creates outgoing connections locally so Windows Zapret can process them. This mode requires both devices to reach each other on the local network and the Windows machine to remain running. UDP behavior needs separate validation.
- Cloudflare WARP as an additional exit, subject to platform feasibility and service terms. A proposed `zapret -> WARP` path needs a separate proof of concept and precise semantics: Zapret may affect the outer connection to Cloudflare, not the encrypted website traffic inside WARP. Do not present this path as supported in Version 1.
- An optional local AI assistant. It may propose validated policy edits and diagnostic commands through a narrow application API, with user review for consequential changes. The core application must not depend on a model.
- Additional proxy protocols beyond VLESS + REALITY.

## 3. Primary user journeys

1. **Connect the system.** Import a `vless://` URI, review the parsed endpoint and REALITY settings, save it, then use the single main connection control to activate the configured routing paths and see an accurate result.
2. **Build a path.** Add or edit a destination selector on the graph, connect it to a compatible processing stage and exit, save, and see the path take effect without editing JSON.
3. **Understand a route.** Enter a domain or IP and see the winning selector expression, precedence, processing stages, exit, and relevant DNS or protocol limitations.
4. **Use Zapret.** Install the verified official package, run its strategy tests from the UI, inspect results, select a strategy, and build a `PC -> selector -> Zapret -> direct` path.
5. **Recover.** If a configuration, core process, update, or strategy fails, show an actionable error and restore the last known working state where possible.

### Interface and main connection control

- Design the interface for a narrow portrait phone viewport first. On Windows, the application window itself opens at a phone-like portrait size; the interface fills it without wide empty side panels. Limit horizontal resizing so the window remains narrow, while allowing useful vertical resizing. The layout must still handle display scaling and keyboard use.
- Use black or near-black as the main surface color, with yellow, amber, and orange for borders, highlights, and other accents. Keep text and state indicators readable. The generated concept images are exploratory references, not pixel-accurate design requirements; adapt the visual implementation to the chosen UI technology.
- Put one large, clearly labeled Connect/Disconnect control at the visual center of the main screen. Show the current state next to it: disconnected, preparing, connecting, connected, disconnecting, or error. Do not indicate success until the required components are active and connectivity has been checked.
- Place user-supplied artwork at the center of the main connection control. Use `assets/images/connect-off.png` for the disconnected state and `assets/images/connect-on.png` for the connected state. Do not make the control depend on artwork availability: keep an accessible label and a simple fallback icon. Show a separate in-progress state while connecting or disconnecting; swap to the connected image only after connection succeeds.
- Expose one accessible name and action for the connection control. Announce the connection status separately as a live region.
- One press of Connect activates the saved policy as one operation: validate it, start the required Xray/TUN components and any selected Zapret strategy, install the effective routes, and report failures. A missing profile, Zapret installation, permission, or other required dependency leads to a guided setup or actionable error, never a false connected state.
- The HTTP health probe shares one deadline across opening the request and receiving its response headers. Judge success by the expected status and close the probe connection without waiting for an error response body.
- Periodic health checks allow at most one in-flight probe. A timed-out probe counts as a missed sample and occupies that slot until it settles. Three consecutive missed or failed samples trigger managed cleanup.
- Disconnect stops scheduled health checks and waits for an in-flight Windows route query to exit. An HTTP health check that finishes after Disconnect starts must not launch a route query.
- Validate the generated configuration with the selected Xray executable before starting any network component. Only after validation succeeds can the selected Zapret strategy start, followed by Xray TUN.
- Time out an unresponsive Xray validator. On timeout or Connect cancellation, stop the owned validation process and remove its temporary configuration before allowing another connection attempt. Show an actionable failure if cleanup cannot finish.
- A second press during startup cancels that attempt and cleans up any processes or routes already started. Keep the control in a cleanup state until cancellation is complete and report any cleanup failure.
- Cancelling while Windows TUN readiness is being checked stops the owned route query before the attempt returns and prevents further readiness retries.
- Retry a timed-out route query within the normal readiness attempt budget after its owned process has stopped.
- Closing the Windows window during startup requests cancellation and waits for cleanup. Closing during an ongoing Disconnect waits for the same cleanup. If cleanup fails, leave the window open so Retry cleanup remains available.
- One press of Disconnect stops the app-managed tunnel and Zapret processes, removes app-managed routing/DNS changes, and returns the machine to its prior network behavior. Graph rules remain saved but are not enforced while disconnected. The app must show when cleanup fails.
- When cleanup fails, the main control offers Retry cleanup and prevents a new connection until cleanup succeeds. A setup error that leaves no resources to clean up keeps the Connect action available.
- If Xray startup and cleanup both fail, preserve the startup cause and the cleanup instructions in the reported error.
- A strategy test must stop its managed Zapret process and remove its temporary domain list before another strategy or connection can start. A test cleanup failure offers the same Retry cleanup action on Home.
- Before measuring the HTTPS baseline, the strategy tester checks that no other Winws process is active and Windows selects a physical IPv4 interface. If the baseline cannot be measured under those conditions, Settings shows the reason.
- Keep graph editing, profiles, Zapret installation and strategy tests, and diagnostics accessible through secondary navigation. These are not separate main power buttons. The graph must support pan/zoom or a focused path view on a narrow screen, with the equivalent list/editor available for accessibility.
- Keep labels, status, errors, and onboarding in English as required by `AGENTS.md`. Avoid a decorative phone frame that consumes usable space; the portrait window itself contains the application interface.

## 4. Typed graph and routing policy

- Provide a real interactive canvas in **Routing** with a PC source and multiple visible exit endpoints: Direct, Block, and named VLESS proxy profiles. Multiple destinations can converge on the same exit or Zapret processor.
- Every graph includes a permanent **Other** node. It represents every connection that matches no enabled path and can be connected to an exit from the canvas or accessible editor. Other cannot be deleted.
- Users can create multiple named Zapret nodes once the verified package is installed. Routing lists these nodes with their current exits and opens the same editor as the canvas. A site can connect to a Zapret node, and the node has one shared exit of Direct or a named VLESS proxy. Reject connections to Block. Editing a processor's exit changes the route for every selector connected to it. Version 1 does not require separate running strategies for different nodes.
- A Zapret node with a Direct exit accepts exact domains, domain suffixes, and built-in service groups. Exact domains scope the selected strategy to the named host alone. Use a suffix to include its subdomains.
- Hostname filters for a later Zapret Direct path respect earlier exact or suffix exceptions. A hostname-free strategy filter cannot override an explicit host exception.
- A Zapret-to-proxy chain routes via the selected VLESS proxy. Windows can apply Zapret to the outer connection made locally; website traffic encrypted inside the proxy is unavailable to Zapret. Validate the implemented chain in a live Windows test.
- Users can drag nodes to arrange the canvas, select a node to edit its destination conditions or settings, and reconnect a path to a compatible exit through its connection handles. Reconnecting changes the saved routing policy after validation; dragging a node changes only saved presentation coordinates, never priority or traffic behavior. Invalid connections show an actionable explanation and preserve the previous policy.
- Share exit endpoints in the canvas without introducing ambiguous routing forks. The domain/compiler may represent each route as its own validated chain, provided endpoint identity, profile choice, and edits remain consistent across all displayed paths. Selecting a different proxy for one path must not silently change other paths.
- Persist canvas positions across restart. Support pan, zoom, and fit-to-content in the narrow portrait window. Keep equivalent editing and reconnection controls available through the keyboard-accessible path list. The supplied graph image illustrates interaction and topology, not a required color scheme or wide window layout.
- When keyboard focus moves to a clipped graph control, pan it into view at the current zoom. This changes the view without changing the saved graph.
- While connected, explain that editing rules or switching routing profiles requires Disconnect. Disable policy-edit controls in the list and both canvas views while allowing layout changes.

- The graph is the primary editor for a versioned, application-owned policy. Its logical nodes and edges are persisted; screen coordinates are presentation metadata. The accessible list/editor must operate on the same policy. The policy remains independent of generated Xray JSON and can be migrated between schema versions.
- Node types are **source** (the Windows PC in Version 1), **destination or selector** (a site, service, domain/IP predicate, or named rule set), **processor** (local Zapret in Version 1), and **exit** (`direct`, `block`, or a named VLESS proxy profile). A route connects the source, one selector expression, zero or more compatible processors, and exactly one exit. The UI may place a destination at the end (`PC -> proxy -> chatgpt.com`) or a rule-set selector before an exit (`PC -> geosite:category-ads-all -> block`). The compiler treats both as destination matching plus a processing/exit path; visual placement does not change packet processing order.
- Conditions in a selector are alternatives. A single Direct selector can match an exact domain, `geosite:deepseek`, or `geosite:twitch`. Group alternatives that use the same Xray field and compile different fields as consecutive rules for the same path. Validate categories against the installed rule data. A destination-only inspection treats process and protocol conditions as unknown unless another alternative proves a match.
- Ignore surrounding whitespace when validating, compiling, and inspecting selector values, including values loaded from saved policies. Match process names with their original case.
- Compile the accepted numeric value of IP selectors. Emit IPv4 octets and CIDR prefix lengths in decimal without changing how the saved selector matches in the inspector.
- Every path has a stable identifier, enabled state, and name. Render disabled selector nodes in gray while keeping them editable. The Default control shows the current Other exit and its graph connection follows that choice. Evaluate enabled paths in list order and use the first path that matches. Show Other, overlaps, shadowed paths, and unavailable dependencies. List order communicates precedence without numeric priority labels. Reordering paths preserves graph coordinates.
- In the path list, name an earlier enabled path when its explicit conditions overlap a later path. Mark a path as shadowed when a single earlier path covers every alternative. Category membership and interactions between different match fields may require an effective-route query.
- Validate graph structure before applying it: no cycles, dangling edges, ambiguous forks, multiple exits on one path, incompatible node orders, unsupported processors, or missing proxy profiles. An unsupported chain must be rejected with a clear explanation; it must never be silently simplified.
- In Version 1, a selector can lead to Direct, Block, a VLESS proxy, or a Zapret node with a compatible exit. Show the complete chain in the inspector. Verify Windows system capture and chosen Zapret strategies.
- For a graph with enabled Zapret paths, select an active physical IPv4 interface before starting TUN and restrict WinDivert to that interface. If no physical route is available, show an actionable error before starting TUN. Reconnect after changing the uplink to bind Zapret to the new interface.
- A graph edge describes an intended policy relationship. The effective path is evaluated per connection; a web page can contact multiple domains and therefore use multiple paths. Show the difference between intended and observed behavior when diagnostics are available.
- Settings opens a live traffic log showing Xray routing decisions with the destination and port, the selected exit, and an optional local timestamp. The Show time switch defaults to off and displays dates as `[YYYY-MM-DD hh:mm]` when enabled. Paths configured with a Zapret processor display the chain, such as Zapret → Direct. This reflects the matched policy path. A separate packet capture is needed to confirm whether WinDivert modified a packet. The viewer keeps the latest 500 decisions in memory while open and discards them on close or when a new connection attempt starts. URL paths, credentials, and raw core output are excluded.
- For a proxy exit, show the saved profile name when it is available as a display label. Keep the generic Proxy label for unknown exits and names containing profile credentials or connection URLs.
- The route inspector validates destination input and displays results only for the domain and IP currently entered. Editing either field clears any previous result.
- DNS, IPv4/IPv6, sniffing, QUIC/UDP, and applications using their own encrypted DNS can affect matching. The application must show limitations rather than imply perfect domain identification.
- For a VLESS profile with plain Vision, reject UDP destination port 443 locally before dialing the server. Keep TCP, other UDP ports, and profiles that explicitly allow UDP/443 on their ordinary paths.
- UDP DNS requests from the Windows TUN to its configured resolvers use TCP upstream when they fall through to Other with the Direct exit. Explicit routes take precedence. The resolver addresses and the selected route stay the same.
- The live traffic viewer can filter by selected route and by destination substring, including a hostname, IP, port, or transport prefix. Direct and Proxy have separate options from their Zapret chains. The Xray events filter shows classified connection events. An empty view shows the off state when disconnected and No records while connected or when a filter has no matches. Changing the filters leaves buffered traffic intact.
- Apply only policies that pass graph, schema, rule-data, and backend validation. After confirmation, Reset profile restores the selected built-in profile's rules, order, and node positions. Reset is available while disconnected. If the preset uses VLESS for Other, keep its valid proxy selection or use the most recent available proxy profile. Leave Other unassigned if no proxy is available.
- The route editor shows validation errors below the relevant field when it loses focus, including category errors from the installed Xray data. Ignore results for fields edited or removed while a check was pending. Use grey placeholder text and Path name as the empty name label. Selecting VLESS proxy initially selects the most recently added available proxy profile. Zapret is selected by connecting to a processor node.

### Built-in routing profiles

- **All Proxy** routes Other through the selected VLESS proxy and has no explicit paths.
- **Zapret Only** routes Discord and YouTube through one Zapret node to Direct. Other uses Direct.
- **Smart Routing** is the existing Standard graph. It retains the same ID when an old installation upgrades. New installations select it by default.

Built-in profiles are editable and permanent. Upgrades add missing presets and preserve saved rules, layout, and the selected profile. If a custom profile already uses a reserved name, add a unique Custom suffix to its name while preserving its ID and policy.

Base Smart Routing on the supplied v2rayN routing example. Send YouTube and Discord through Zapret to Direct once Zapret is installed. Block the advertising geosite. Keep Twitch and DeepSeek as alternatives on one Direct path. Preserve the supplied direct IP, private, and Russian routes. Send Other through a proxy and require a profile selection when no proxy is available.

Retain the BitTorrent direct rule and the case-sensitive executable-name alternatives for Battle.net and Hearthstone. Xray must identify the protocol or local process for these rules to match. Smart Routing uses Uni VPN's Windows TUN DNS settings.

### Reference graph

The following is a target for expressiveness and a test fixture for graph semantics. `Cloudflare WARP` remains a later-phase exit; its path must appear as unavailable in Version 1, not as a working route.

| Logical path | Version 1 expectation |
| --- | --- |
| `PC -> Zapret -> Cloudflare WARP -> youtube` | Unsupported pending WARP integration and a chain proof of concept; do not claim Zapret modifies YouTube traffic inside WARP. |
| `PC -> Zapret -> discord` | Supported as Zapret processing followed by an implied direct exit; test web access and voice/UDP separately. |
| `PC -> geosite:category-ads-all -> block` | Supported, subject to installed category data. |
| `PC -> [geosite:category-ru, geoip:ru] -> direct` | Supported when either the domain category or the destination IP category matches. |
| `PC -> VLESS proxy -> chatgpt.com` | Supported through the user's imported profile. |

Selector and destination nodes may appear at different positions in the drawing, as shown above. The inspector must reveal the actual rule evaluation, processing order, and exit. A broad RU or advertising match must not override a higher-priority explicit site path unless the user intentionally orders it that way.

## 5. Windows components

- **UI:** shared phone-first design in a narrow portrait Windows window, one main connection control, a typed graph, equivalent path list/editor, profile management, Zapret management, and diagnostics.
- **Policy service:** validates graph shapes and selector logic, resolves precedence, computes effective paths, and generates backend configurations. It must be testable without a running UI.
- **Rule data:** use the `geosite` and `geoip` datasets bundled with the pinned Xray release, record their provenance, and validate categories referenced by routing policies. Category membership and IP geolocation are approximations that can change between releases.
- The inspector in Routing identifies data from the verified Xray release, a locally selected comparison executable, or an unavailable core. Category inspection reports the actual source used without exposing local paths.
- **Xray adapter:** manages the pinned Xray-core version, profile import, configuration validation, lifecycle, TUN/system-routing integration, and logs with secrets redacted.
- The final Versions card in Settings lists the application version and the versions of installed pinned components. Settings can install a missing pinned component. Change component pins only through a new application build after compatibility testing.
- Zapret strategy tests show results as they become available. Passed checks are green and failed checks are red. Cancel stays at the bottom of the test screen. Leaving the screen keeps the test running and Home shows Testing Zapret strategies with Press to cancel on the main control. Tests block VPN startup for every routing profile and cannot start while the VPN is connected.
- Run strategies in natural numeric order. Show the individual HTTPS, TLS 1.2, TLS 1.3, and IPv4 ping outcomes per Discord and YouTube endpoint. Summarize HTTPS gains and losses separately per service. A partial improvement is visible and leaves the selected strategy unchanged.
- Portable Windows packages include the pinned Xray executable, adjacent Wintun DLL, rule databases, and notices. Verify the bundled file hashes before use. Start with the verified bundled core without downloading it. The Settings installer remains available to restore a missing or damaged core and for development builds.
- Packaging leaves the Windows Release runner launchable with the same pinned Xray files as the portable package. Local packaging publishes a ZIP, its checksum, and the unpacked directory with the same base name under `releases/current/`. Only the previous ZIP and checksum are retained under `releases/history/`. Explicit distribution output produces a ZIP and checksum.
- Before using the pinned Xray installation, compare the executable, Wintun DLL, and both rule databases against the file hashes from the verified release. The Settings installer can repair missing or damaged files. Verify the complete replacement before moving the old directory aside and preserve that directory for recovery.
- **Zapret adapter:** manages the pinned Windows package, strategy selection, test execution, and lifecycle. Use official release assets and verify source and integrity before execution.
- Check the installed Zapret executable, runtime libraries, and driver against the supported release before launch. The Settings installer can replace an incomplete or damaged installation. Keep the previous directory as a backup and leave other installed releases available.
- **Windows startup privileges:** packaged Windows builds require an administrator token at launch for system TUN and Zapret. A standard launch requests elevation through Windows before opening the UI. Declining elevation leaves the application closed. Debug builds support unprivileged development and UI tests, with privilege checks before privileged operations.
- **Local state:** persist policy and non-secret preferences with schema migration; store credentials separately using a Windows credential facility.
- Subscription import uses a total download deadline. Abort a request that exceeds the deadline while waiting for response headers. A failed import displays a credential-free error and leaves saved profiles and subscription preferences intact.

The preferred starting stack is Flutter for the UI and Xray-core for the VLESS + REALITY and routing engine. Choose the Windows integration mechanism after a proof of concept confirms TUN operation and coexistence with the selected Zapret strategy. Record that choice in an ADR.

## 6. Acceptance criteria for Version 1

- A user can import a valid VLESS + REALITY profile for their VPS, connect, disconnect, and receive accurate status and useful errors without using a terminal.
- The Windows window opens at a phone-like portrait size without empty side panels. The primary connection control is visually central, keyboard accessible, and clearly reports every transition and failure. Resizing and display-scaling checks keep all essential controls usable.
- The Windows runner fits the window within the monitor work area at startup and when the DPI changes. If the display is too small for the normal minimum size, allow resizing down to the available space.
- The connection control displays the appropriate user-provided disconnected or connected artwork when available, preserves an accessible label, and uses a fallback if an image is absent or fails to load. It never shows the connected artwork before successful activation.
- The single Connect action activates all components required by the saved policy; Disconnect removes app-managed network changes and stops app-managed processes. Missing dependencies and partial startup or cleanup failures are visible and covered by integration and smoke tests.
- A user can create, connect, reorder, edit, disable, and delete typed paths in either the graph or list. Both views remain consistent after restart. Invalid chains are rejected with actionable explanations.
- The editor opened from a graph node saves enablement, relative order, and other path edits together. Deleting a path requires confirmation.
- A user can see Direct, Block, and proxy endpoints together, drag destination/processor nodes, edit them from the canvas, and reconnect a destination path to another compatible endpoint. Restart preserves node positions and routing choices. Tests verify that dragging preserves generated routing and that reconnecting changes the intended path only; invalid reconnections preserve the prior state.
- Direct, Block, and VPS paths produce the expected observed result for representative domains and IPs. The path inspector shows the winning selector, processors, and exit. It shows Other when no path matches.
- The reference graph's Version 1 paths can coexist. Advertising categories block, connections matching either RU condition go direct, a specific site uses VLESS, and Discord uses local Zapret. Tests verify OR semantics and ordering when categories overlap explicit destinations.
- The pinned Zapret package can be installed and its strategies tested from the UI. At least one representative site can be routed through local Zapret while a second site uses VLESS and a third goes direct on the same machine.
- A bad profile, invalid rule, interrupted update, or failed backend start does not silently leave the system in an unintended routing state. The app reports the failure and restores or clearly identifies the prior state.
- Automated unit and integration suites pass. A documented Windows end-to-end smoke run covers import, the main connection control and state transitions, connection, disconnection and cleanup, graph editing, OR selector lists, each Version 1 path shape, restart persistence, Zapret test execution, and recovery.
- The release includes English documentation, third-party license notices, reproducible build instructions, and a clear statement of supported Windows versions and known limitations.

## 7. Open decisions and validation work

- Confirm the minimum supported Windows version on clean systems. The portable ZIP is the current development distribution. Installer and application update formats remain open.
- Xray TUN and WinDivert coexistence have been verified in the native test runner. The portable release also passed IPv4 VLESS Connect and Disconnect on the development machine. Complete the physical-interface DNS audit, IPv6 egress checks, and packaged system smoke on a clean machine.
- The Zapret adapter downloads the pinned official Flowseal asset and verifies it against the SHA-256 recorded for this build before publication. Continue testing the recovered and updated package on real Windows networks.
- Version 1 starts with verified Xray v26.10.31 and its bundled geodata. Validate referenced categories with the pinned executable before saving a policy.
- Repeat the fixed-geodata compatibility contract when changing the pinned Xray version. The tested 26.10.21 and 26.10.31 cores agree on the covered OR lists, path order, and inspector decisions. [Core comparison procedure](WINDOWS_SMOKE.md#compare-routing-across-xray-versions)
- Version 1 starts with bounded Discord and YouTube domain groups taken from the pinned Flowseal 1.10.4 host lists. Keep the expansion shared across the editor, compiler, inspector, and Zapret hostlist. Revisit list updates and endpoint coverage before release; service groups must not imply complete application coverage.
- Establish measurable connectivity tests for Discord, YouTube, and a general HTTPS site without claiming that one successful HTTP request proves full service functionality.
- Determine the Windows-to-Android LAN transport, authentication, discovery, and UDP support in a later phase.
