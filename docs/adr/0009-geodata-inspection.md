# ADR 0009: Conservative inspection of installed geodata

Date: 2026-11-25

Read the selected Xray executable's adjacent `geosite.dat` and `geoip.dat` for a policy preview. Keep category availability validation through Xray itself unchanged. Only load categories referenced by enabled paths, bound input file sizes, parse outside the UI isolate, and discard the snapshot on the next inspection rather than caching it across component changes.

Use a narrow bounded protobuf reader for the pinned schema without adding a runtime dependency or executing a core process for every destination query. It supports domain substring, suffix, full match, and IPv4/IPv6 CIDR entries. Regex and reversed geoip semantics remain Unknown; missing/corrupt files also remain Unknown. Never interpret unsupported or absent data as a definite miss. Normal first-match priority and AND evaluation still apply to category results.

The alternative is asking Xray to evaluate every query through an API or reproducing every matching engine. An API integration would require extra core configuration and lifecycle management; translating Go regex semantics into Dart would risk false certainty. The conservative reader leaves those cases explicit.

Settings shows a data-loading note and marks the result as a saved-policy preview. A changed policy invalidates the result. No DNS lookup or packet observation is performed. Membership and geolocation are approximate, data provenance/update rollback remain separate work, and live route behavior still requires network verification.
