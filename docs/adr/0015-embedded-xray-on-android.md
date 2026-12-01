# 0015. Embed Xray in the Android VPN service

- Date: 2026-12-01
- Status: Accepted

## Decision

Use Android's `VpnService` and the pinned official libXray Android library. The service owns the TUN file descriptor and supplies Xray with a callback to protect its outgoing sockets. Flutter sends the same compiler output through a platform channel. The native code keeps the startup configuration in process memory.

## Alternatives and consequences

A separate executable would need a cross-process mechanism for passing the TUN descriptor and protecting sockets. A custom native bridge would also require tracking upstream changes for each supported ABI. The pinned library provides both hooks and lets the network session outlive the Flutter activity. Core startup and shutdown still need serialization because libXray manages one process-wide instance. Each library update requires checking artifact integrity, licenses, and VPN lifecycle and routing on a physical device.
