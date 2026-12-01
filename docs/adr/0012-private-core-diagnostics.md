# ADR 0012: Fixed summaries for core diagnostics

Date: 2026-11-25

## Context

The first live TUN check passed for IPv4 web traffic and disconnect restoration, but Discord voice remained at Connecting. The backend discarded Xray's output. Displaying raw logs or applying a list of redaction expressions would risk exposing profile credentials, subscription data, visited destinations, and local paths.

## Decision

Run the managed Xray process at the `info` log level because connection failures can appear there. Consume stdout and stderr separately, projecting recognized failures onto a closed enum with fixed English messages. Unknown warning/error lines become a fixed generic warning; unrelated informational lines and the ordinary core-start warning are ignored. Never attach captured substrings or raw exceptions to a diagnostic entry.

Buffer at most 8192 bytes per line and discard an oversized line through its next newline. Accept malformed UTF-8 without retaining it. Aggregate by category, cap counters at 999999, and coalesce UI notifications over 250 ms. Entries contain only a category, count, and observation time. They remain in memory after Disconnect so a user can inspect a failed attempt; a new connection attempt resets them and ignores late output from an older process. Clearing the visible events leaves collection active.

Expose the optional diagnostic source through the controller in Settings. Diagnostic events are advisory and never change connection status, routing policy, flow, or IPv6 behavior. Raw logs are neither written to disk nor offered for export by this feature.

## Consequences and validation

Privacy no longer depends on finding every credential format. Summaries lose destination attribution and cannot establish which application failed; the UI states this limitation. Empty diagnostics do not establish that all traffic works, and messages emitted only at debug level are not captured. Info logging increases the managed process's output volume, but storage and UI update frequency are bounded.

Unit tests cover classification, framing, malformed and oversized input, stream failures, immutable snapshots, count/notification limits, clearing, and attempt isolation. A widget journey verifies live updates and clearing without disconnect. A real pinned Xray process with a deliberately unused loopback VLESS port verifies failure reporting without TUN, administrator rights, credentials, or external network access. Temporary defects and their observed failures are recorded in `docs/TESTING.md`. Live TUN diagnostics and Discord remediation still require a controlled manual reproduction.

## Android transport

The pinned Android library does not expose a log callback. The foreground service creates an anonymous pipe and gives the core a path to its write descriptor. It continuously drains the read descriptor on a separate thread and bounds the queue to 64 in-memory lines of at most 8192 bytes each. The queue discards old data when the Flutter client stops polling. Configuration validation disables logging. No raw log file, Android system log forwarding, or log export is required.

Flutter drains the pipe queue when it checks service state and passes each line through the existing diagnostics classifier. The traffic viewer keeps parsed destinations and selected exits while the screen is open and clears them when it closes. The pipe is independent of the TUN descriptor and closes when the Android service stops.
