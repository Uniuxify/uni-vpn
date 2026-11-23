# ADR 0001: Flutter application stack

Date: 2026-11-22

Status: Accepted

## Context

Version 1 targets Windows, but the user wants the same phone-first interface on Android later. Flutter 3.50.1 is available in the development environment. The Windows C++ workload is still required to compile the native runner; Flutter Web and widget tests can validate shared UI work in the meantime.

## Decision

Use Flutter and Dart for the shared UI, routing policy, VLESS profile parsing, and Xray configuration generation. Keep OS-facing process, storage, and privilege operations behind narrow interfaces. The Windows implementation launches a pinned external Xray-core binary and manages Zapret separately. Android will supply a different VPN adapter when that phase begins.

The UI fills a narrow portrait Windows window, with the user's connection artwork on the main control. Horizontal resizing stays within phone-like bounds. All policy data is independent of widget layout.

## Alternatives

- Electron and React were prototyped while Flutter was unavailable. They were dropped before the first implementation commit once Flutter was installed, because a single Flutter UI better meets the stated Windows/Android design goal.
- Separate native Windows and Android UIs would require maintaining the same graph interaction twice.

## Consequences

- Native Windows builds require the Visual Studio Desktop development with C++ workload, including CMake and Windows SDK.
- Sensitive profiles use platform secure storage. Non-secret policy is kept in application support storage.
- The Windows system integration and Android VPN service remain separate code paths. They must have contract and platform smoke tests.
- Xray and Zapret are external components with separately pinned versions, licenses, update provenance, and release checks.
