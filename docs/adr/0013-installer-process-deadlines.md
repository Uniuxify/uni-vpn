# ADR 0013: Own installer processes through timeout cleanup

Date: 2026-11-25

## Context

Wrapping `Process.run` in `Future.timeout` stopped waiting for Xray/Zapret installation without terminating PowerShell. The adapter could report failure and delete its temporary script while the installer continued modifying files. Retrying could start another installer concurrently.

## Decision

Both Windows adapters use one runner instance per component. Start the bundled PowerShell script directly with a hidden, non-interactive window, retain its process, and consume/discard stdout and stderr concurrently. Completion requires process exit and both output streams finishing. Apply the existing three-minute runtime limit after process creation; on expiry or an output-stream failure, signal that process and wait up to three seconds for its exit.

If exit cannot be confirmed, retain the process for the next retry and report incomplete cleanup. A retry must finish that cleanup before preparing script files or starting another process. Reject overlapping calls, including calls made while launch is pending. Delete the temporary script only after the runner has no active process. Observe a queued exit before deciding whether to signal again. Do not find or kill processes by executable name.

Expose process start and application-support directory boundaries for deterministic adapter contracts. Production defaults still use Dart process APIs and the normal Windows application-support directory. Raw process output and launch exceptions do not enter UI errors. Nonzero exit codes remain failures handled by the existing adapters.

The Xray installer verifies the pinned hash and required files in an isolated sibling staging directory before moving an incomplete installation to a uniquely named `.incomplete` sibling. It publishes the verified version with an atomic directory rename that cannot merge into an existing directory. If publication fails and the version path is still free, it restores the incomplete directory. A later retry can proceed if interruption left a staging directory or backup.

## Evidence and limits

Eight tests cover both bundled-script adapter contracts, overlap, retained-process retry, output errors, launch-error sanitization, both output pipes, and real process termination with an unrelated control process. The real timeout fixture confirms startup before applying its deadline and must not reach its delayed file write. Mutation evidence is recorded in `docs/TESTING.md`.

This is a process-runtime deadline, not a deadline on OS process creation or local script preparation. The bundled installer scripts do not launch separate download/extraction child executables; adding them would require process-tree deadline ownership. The native app's existing Job Object remains responsible for descendants on application exit. Stopping a process does not roll back a version already committed or remove every interrupted staging directory. Real interrupted-download/archive recovery, successful UI installation, and update rollback remain separate release gates.
