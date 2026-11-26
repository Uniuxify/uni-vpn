# 0006: Protect the short-lived Xray configuration directory

Status: Accepted, 2026-11-25.

## Context

Xray reads a JSON configuration containing VLESS credentials at startup. The app already deletes that file after its health checks, but it previously wrote the file directly to the application support directory with inherited Windows permissions.

## Decision

Create a dedicated `private` child directory in the application support area. Before writing any configuration, replace that directory's access control list with full control for the current Windows user, SYSTEM, and Administrators only. Do not inherit other entries. A failure to set the ACL aborts connection before credentials are written. New configuration files inherit the restricted ACL. Remove a stale configuration from both the new directory and the old support-directory location when preparing the backend.

Use a fixed PowerShell script with the directory path passed through a process environment variable, not interpolated into command text. Persist only the modified DACL through `.NET Directory.SetAccessControl`. Native non-elevated verification exposed `Set-Acl` requesting `SeSecurityPrivilege`; the application must not require audit privileges for ordinary startup. Keep helper errors generic so local paths and raw process output are not disclosed.

## Consequences

Tests on Windows add a broad Everyone permission to a disposable directory, then verify that the protected directory and its newly written file contain only the three expected identities. They also verify removal of the old temporary configuration. The test does not use a real subscription or key.

The file still exists in plaintext for the short Xray validation and startup interval. The current ACL protects against ordinary other-user access, but it is not a defense against an administrator or a process running as the same Windows user. Crash recovery and orphaned Xray processes remain separate work.

When Windows refuses to delete the active configuration, retain it as pending cleanup until deletion succeeds. The main control can retry after the file is available and blocks reconnecting while cleanup remains incomplete. Report the deletion error without the local file path.
