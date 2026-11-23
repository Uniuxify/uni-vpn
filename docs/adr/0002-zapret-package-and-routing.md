# ADR 0002: Zapret package and selected-domain processing

Date: 2026-11-23

Status: Accepted for the current implementation, pending native traffic validation

## Context

Flowseal's Windows package contains `general*.bat` strategies. Each script starts `winws.exe` with broad default hostlists and IP sets. Running a batch file unchanged would affect sites beyond the graph's Zapret paths and would make process ownership and cleanup difficult.

## Decision

Read release metadata from the official Flowseal GitHub API. Require a non-draft, non-prerelease version, the expected ZIP asset, and its SHA-256 digest. Download the archive from the fixed official release URL, verify its digest, and install versions side by side without deleting the previous version.

The application reads a selected `general*.bat` as data. It extracts the `winws.exe` argument list, replaces package hostlists with a generated list of enabled graph domains, removes IP-set and game-filter groups, and starts `winws.exe` directly. It never invokes the strategy batch file. This parser is contract tested against every strategy in the pinned 1.10.4 ZIP. The application tracks only the process it started and stops it on disconnect or a failed Xray start.

For now, a Zapret path must contain exactly one domain suffix condition and a direct exit. Other selectors are rejected before saving because the current hostlist translation cannot faithfully isolate them. This is an implementation limit, not a change to the product specification. Site subdomains and encrypted DNS behavior still require real Windows testing. A future processor may broaden selector support after an exact semantics proof.

## Consequences

- The selected strategy keeps its packet manipulation flags but uses graph domains instead of the package's broad lists. Discord-only filters are included only for a Discord suffix path.
- The app may need administrator rights to launch WinDivert. The current process does not elevate itself.
- Release metadata and a matching digest from GitHub do not prove that a strategy works on a particular ISP. The UI must run behavioral tests and present results before recommending a strategy.
- Native coexistence of Xray TUN and WinDivert remains a release gate. Configuration parsing tests are insufficient evidence of traffic behavior.
- The package's MIT terms and WinDivert's LGPLv3/GPLv2 choice require appropriate notices when distributing binaries.
