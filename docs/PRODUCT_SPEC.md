# Product Specification

Status: Initial specification, 2026-11-22.

## 1. Purpose

Build an open-source Windows desktop client that makes traffic routing understandable and easy to edit. The primary connection is a user-owned VPS using VLESS + REALITY. Users can see and edit destination groups on a graph, route them directly or through the VPS, block them, or use a locally running Windows Zapret strategy. The application must work without routine command-line interaction.

## 2. Scope and milestones

### Version 1: Windows

1. Import a VLESS + REALITY URI or enter the profile fields manually. Store sensitive fields securely. Connect and disconnect through Xray-core.
2. Capture application traffic in a Windows system-wide mode and apply domain and IP routing rules. Provide clear status and failure recovery.
3. Edit the same routing policy through a visual graph and an accessible list. Show the effective action for a selected destination.
4. Support four actions: `direct`, `block`, `vless_proxy`, and `zapret_local`. `zapret_local` means the connection exits from the Windows machine and is processed by a selected local Zapret strategy; it is not a remote proxy.
5. Install, check for updates, update, start, stop, and test the Windows Zapret package from its official release source. Preserve user data and the last working version on update failure.
6. Provide diagnostics and automated tests for the core journeys, including a release smoke test on Windows.

### Later phases, outside Version 1

- Android client using a shared policy model and a platform-specific VPN service.
- A LAN companion mode: Android sends selected traffic to an authenticated proxy on the Windows machine, which creates outgoing connections locally so Windows Zapret can process them. This mode requires both devices to reach each other on the local network and the Windows machine to remain running. UDP behavior needs separate validation.
- WARP as an additional exit action, subject to platform feasibility and service terms.
- An optional local AI assistant. It may propose validated policy edits and diagnostic commands through a narrow application API, with user review for consequential changes. The core application must not depend on a model.
- Additional proxy protocols beyond VLESS + REALITY.

## 3. Primary user journeys

1. **Connect to a VPS.** Import a `vless://` URI, review the parsed endpoint and REALITY settings, save it, connect, and see a meaningful connectivity result.
2. **Route a site.** Add a domain or service group to the graph, choose an action, save, and see the new effective route without editing JSON.
3. **Understand a route.** Enter a domain or IP and see the winning rule, its precedence, the chosen exit, and relevant DNS or protocol limitations.
4. **Use Zapret.** Install the verified official package, run its strategy tests from the UI, inspect results, select a strategy, and route a service to `zapret_local`.
5. **Recover.** If a configuration, core process, update, or strategy fails, show an actionable error and restore the last known working state where possible.

## 4. Routing policy

- Policy is stored in an application-owned, versioned schema independent of Xray JSON and graph layout. The graph is a view and editor of this policy, not the policy itself.
- A rule has an identifier, enabled state, human-readable name, match criteria, action, and explicit precedence. Match criteria initially include exact domain, domain suffix, IP address, CIDR, and named service group. The UI must distinguish these match types.
- The first matching enabled rule wins. The default action must be visible and editable. Conflicting or shadowed rules must be detectable before applying a policy.
- A destination has one effective action. A graph edge represents that policy choice, not a guarantee that every packet of a web page takes the same path. A page may contact multiple domains.
- DNS, IPv4/IPv6, sniffing, QUIC/UDP, and applications using their own encrypted DNS can affect matching. The application must show limitations rather than imply perfect domain identification.
- Apply only configurations that pass schema validation and Xray validation. Keep the previous working policy available for rollback.

## 5. Windows components

- **UI:** accessible desktop interface with a graph, rule list, profile management, connection status, Zapret management, and diagnostics.
- **Policy service:** validates rules, resolves precedence, computes effective routes, and generates backend configurations. It must be testable without a running UI.
- **Xray adapter:** manages the pinned Xray-core version, profile import, configuration validation, lifecycle, TUN/system-routing integration, and logs with secrets redacted.
- **Zapret adapter:** manages the pinned Windows package, release metadata, strategy selection, test execution, lifecycle, and update rollback. Use official release assets; verify source and integrity before execution.
- **Privileged operations:** isolate administrator-only work in a narrow component. The UI should not need elevated privileges for ordinary editing and viewing.
- **Local state:** persist policy and non-secret preferences with schema migration; store credentials separately using a Windows credential facility.

The preferred starting stack is Flutter for the UI and Xray-core for the VLESS + REALITY and routing engine. Choose the Windows integration mechanism after a proof of concept confirms TUN operation and coexistence with the selected Zapret strategy. Record that choice in an ADR.

## 6. Acceptance criteria for Version 1

- A user can import a valid VLESS + REALITY profile for their VPS, connect, disconnect, and receive accurate status and useful errors without using a terminal.
- A user can create, edit, disable, and delete routing rules in either the graph or list. Both views remain consistent after restart.
- Direct, block, and VPS routes produce the expected observed result for representative domains and IPs. The route inspector identifies the winning rule and default action.
- A selected Zapret strategy can be installed or updated and tested from the UI. At least one representative site can be routed through local Zapret while a second site uses VLESS and a third goes direct on the same machine.
- A bad profile, invalid rule, interrupted update, or failed backend start does not silently leave the system in an unintended routing state. The app reports the failure and restores or clearly identifies the prior state.
- Automated unit and integration suites pass. A documented Windows end-to-end smoke run covers import, connection, route editing, each Version 1 action, restart persistence, Zapret test execution, and recovery.
- The release includes English documentation, third-party license notices, reproducible build instructions, and a clear statement of supported Windows versions and known limitations.

## 7. Open decisions and validation work

- Confirm minimum supported Windows version and installer/update format.
- Prototype Xray system-wide capture, DNS handling, IPv6, and coexistence with WinDivert before locking the architecture.
- Define the exact trusted release source and integrity verification method for Zapret assets.
- Decide which service groups ship by default and how their domain/IP lists are maintained.
- Establish measurable connectivity tests for Discord, YouTube, and a general HTTPS site without claiming that one successful HTTP request proves full service functionality.
- Determine the Windows-to-Android LAN transport, authentication, discovery, and UDP support in a later phase.
