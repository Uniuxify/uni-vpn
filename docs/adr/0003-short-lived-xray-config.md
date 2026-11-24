# ADR 0003: Short-lived Xray configuration file

Status: Accepted, 2026-11-24.

## Context

Xray's process interface consumes a JSON file. The generated configuration contains VLESS credentials. Keeping that file for the whole connection exposes it longer than Xray needs it.

## Decision

Write the configuration only for Xray validation and startup, then delete it after the health probe succeeds. Delete it on startup failure as well. On each application launch, remove a stale configuration left by a crash before loading user state. The file remains in the user's application support directory while it exists.

## Consequences

Normal connections no longer leave a plaintext configuration file on disk after startup. A crash during startup may leave it until the next application launch. This does not stop an orphaned Xray process or restore network routes; those problems need separate lifecycle work. Windows file ACL enforcement remains a release gate.
