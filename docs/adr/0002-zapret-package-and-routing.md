# ADR 0002: Zapret package and selected-domain processing

Date: 2026-11-23

Status: Accepted for the current implementation, pending native traffic validation

## Context

Flowseal's Windows package contains `general*.bat` strategies. Each script starts `winws.exe` with broad default hostlists and IP sets. Running a batch file unchanged would affect sites beyond the graph's Zapret paths and would make process ownership and cleanup difficult.

## Decision

Read release metadata from the official Flowseal GitHub API. Require a non-draft, non-prerelease version, the expected ZIP asset, and its SHA-256 digest. Download the archive from the fixed official release URL, verify its digest, and install versions side by side without deleting the previous version.

The installer extracts into a unique staging directory beside the final release directory. It checks the required binary files and strategy layout and writes the verification marker before publishing the directory with a same-volume rename. A failed extraction leaves the previous version available. A forcibly stopped process can leave a staging directory that a later attempt ignores. If the requested version already has an incomplete installation, the installer moves it to a unique `.incomplete` sibling only after validating the replacement. If publication fails and the version path is still free, it restores the incomplete directory. Complete older releases remain available for rollback.

The application reads a selected `general*.bat` as data. It extracts the `winws.exe` argument list, replaces package hostlists with a generated list of enabled graph domains, removes IP-set and game-filter groups, and starts `winws.exe` directly. It never invokes the strategy batch file. This parser is contract tested against every strategy in the pinned 1.10.4 ZIP. The application tracks only the process it started and stops it on disconnect or a failed Xray start.

For now, a Zapret path must contain exactly one domain suffix condition and a direct exit. Other selectors are rejected before saving because the current hostlist translation cannot faithfully isolate them. This is an implementation limit, not a change to the product specification. Site subdomains and encrypted DNS behavior still require real Windows testing. A future processor may broaden selector support after an exact semantics proof.

## Consequences

Follow-up, 2026-11-25: inline `--hostlist-domains` entries are also scoped. For an inline-only profile, intersect the package suffixes with graph suffixes on DNS-label boundaries and omit a profile with no overlap. For a profile combining file and inline lists, replace the combined include lists with one generated graph hostlist. Reject inline selector forms whose semantics are not implemented. Selecting only `discord.com` must not implicitly select `discord.media`; selecting the complete Discord service group retains its media profile. The pinned 1.10.4 package contains 22 strategies, 21 with an inline media profile.

This correction covers hostname include lists, not complete isolation of protocol-only UDP profiles. Discord/STUN filters contain no hostname and remain a separate validation concern. Domain matching alone also does not establish the route of voice UDP. Their coexistence with graph precedence and other applications must be resolved and verified before claiming complete selected-site processing.

Follow-up, 2026-11-25: preserve the package's separate Google/YouTube profile by intersecting `list-google.txt` with the graph on DNS-label boundaries. Skip this profile when the intersection is empty. The general profile remains available for selected custom domains. The adapter reads the Google list from the verified installed package, and asks the user to reinstall if that file is missing.

Follow-up, 2026-11-26: require `lists/list-google.txt` during staging validation and installed-version discovery. An archive without it is rejected before publication. The app continues to offer the newest complete version it can find. Discovery checks existing installations against the same requirement.

Installing a release blocks concurrent Connect. The controller confirms that the downloaded release exposes strategies before changing the active release. It keeps a selected strategy when its name still exists. When an update removes that name, the selection remains empty across restart until the user selects a strategy or runs the strategy test. Older package files remain installed.

Settings allows switching between verified installed versions while disconnected. The active version is saved separately from the strategy name and restored on startup. Install activates the new version after validation. Switching back reuses the saved strategy when that version provides it. When the chosen version becomes unavailable, discovery falls back to the newest complete installation and requires a valid compatible strategy before Connect.

Follow-up, 2026-11-26: bind WinDivert capture to the active physical IPv4 interface selected before TUN startup. Both graph connections and standalone Settings strategy tests use this binding. The app reports an error if it cannot determine the interface. A connected strategy keeps that interface until disconnect. Settings tests run with the Uni VPN tunnel disconnected and measure HTTPS over the current Windows routes.

Zapret scope generation uses the graph's precedence analysis to skip completely shadowed paths and any fully shadowed suffix in a named group. Retained suffixes carry exclusions for exact hosts and nested suffixes selected by earlier routes without direct Zapret processing. The compiler emits separate Winws profiles when the exclusions differ. An earlier exact Zapret match can therefore remain enabled inside a later excluded suffix. Earlier IP and category alternatives still require separate validation. A graph with only shadowed Zapret paths can connect without starting Zapret. [Zapret hostname filtering](https://github.com/bol-van/zapret/blob/master/docs/readme.en.md#domain-name-filtering)

- The selected strategy keeps its packet manipulation flags but uses graph domains instead of the package's broad lists. A hostname-free Discord profile is included only when the complete configured Discord service group has no explicit exclusions.
- The app may need administrator rights to launch WinDivert. The current process does not elevate itself.
- Release metadata and a matching digest from GitHub do not prove that a strategy works on a particular ISP. The UI must run behavioral tests and present results before recommending a strategy.
- Native coexistence of Xray TUN and WinDivert remains a release gate. Configuration parsing tests are insufficient evidence of traffic behavior.
- The package's MIT terms and WinDivert's LGPLv3/GPLv2 choice require appropriate notices when distributing binaries.
