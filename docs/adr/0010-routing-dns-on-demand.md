# ADR 0010: Resolve domains when evaluating IP conditions

Date: 2026-11-25

Use Xray routing `IPOnDemand` instead of `IPIfNonMatch`. The compiler appends an explicit default rule; with `IPIfNonMatch` that catch-all can win the first pass before domain destinations resolve, bypassing domain+IP AND rules. A real Xray integration test reproduced the failure with domain+CIDR and confirms the fix with geosite+geoip as well.

Resolution occurs when an evaluated rule needs IP matching, using the configured built-in DNS resolvers. Earlier explicit domain rules can still win without this extra resolution. Evaluating an earlier IP rule can resolve a domain before its eventual proxy, direct, or block exit is chosen. Users must understand this DNS behavior when arranging priorities; the final exit does not by itself describe where routing DNS queries go.

The deterministic integration test substitutes loopback HTTP capture/transport and static DNS hosts while preserving generated routing. It verifies explicit allow before a broad block, blocked domains, domain+IP agreement/disagreement, category AND, and default block; exactly three requests reach the local target. It does not start TUN, contact public DNS, or prove system-wide traffic behavior.

References: [Xray routing strategies](https://xtls.github.io/en/config/routing.html).
