# ADR 0007: Bind app descendants to a Windows job

Date: 2026-11-25

## Decision

Before initializing Flutter, the Windows runner creates an unnamed Job Object with `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE` and assigns itself to that job. Its non-inheritable handle stays open until Windows closes the runner's handles on exit. It must never be closed early because the runner is also a member. Normal Dart shutdown still stops components explicitly and reports cleanup failures.

If setup fails, show a native startup error and exit before starting network components. Do not silently run without process ownership protection. Windows job inheritance scopes this to the app's descendants; it does not search for process names or kill other VPN clients.

## Alternatives and consequences

A persisted PID list risks PID reuse and cannot by itself prove ownership. A watchdog process introduces another process that must survive reliably. Per-child job assignment after `Process.start` leaves a startup race; assigning the runner before it creates children avoids that race under normal Windows job inheritance.

This affects all descendants, including temporary installer and PowerShell helpers. Closing or terminating the app can interrupt those operations and leave staging files. Existing working versions must remain intact. Restrictive enclosing jobs may reject nested job assignment; the client then refuses startup. This does not add a privileged service or support earlier Windows versions lacking nested jobs.

The native CTest harness uses the same production header. It checks child termination on normal parent exit and forced parent termination, and confirms a control process outside that parent survives. Removing kill-on-close made both tests fail while the control survived; restoring it passed. This proves native descendant cleanup, not Xray route/DNS restoration, WinDivert cleanup, or the full Flutter-to-process integration. Those remain live release gates.

Reference: [Microsoft Job Objects documentation](https://learn.microsoft.com/en-us/windows/win32/procthread/job-objects).
