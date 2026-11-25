# 0005: Check the Windows TUN route before showing Connected

Status: Accepted, 2026-11-25.

## Context

A successful request through Xray's local HTTP proxy proves that the VLESS outbound works, but does not prove that Windows is sending system traffic through this application's TUN. Another VPN can carry that request while its own default route remains active. Policies containing only direct or block exits also have no VLESS outbound to probe.

## Decision

Keep the VLESS HTTPS health check when an active VLESS outbound exists. For a policy without VLESS, use a loopback HTTP target through Xray's local health proxy and direct outbound. Before reporting Connected, query Windows for the `uni-vpn` adapter, its IPv4 default route, configured IPv4 DNS servers, and the effective route to `1.1.1.1`. The effective route must use `uni-vpn`. A failed check rolls back the app-managed Xray and Zapret processes.

Configure Xray's `autoSystemWfpBlockLeak` with `dns` and `misconfigtun` beside the existing automatic routes and DNS servers. Xray's [TUN documentation](https://xtls.github.io/en/config/inbounds/tun.html) describes these controls and the risk of DNS requests leaving through other interfaces.

Follow-up, 2026-11-26: require the configured `::/0` route on `uni-vpn` and verify that Windows selects the same adapter for a public IPv6 routing probe. The query checks route selection without sending a probe packet. It applies at startup and to the periodic health check, including on a host whose physical network has no IPv6 default route.

## Consequences

The status now requires evidence of a working health outbound and the application's system route. The Windows route query is read-only and uses built-in PowerShell networking commands. It does not start or stop another client's processes. A current `xray_tun` adapter was inspected read-only while developing this check; it was not treated as the application's `uni-vpn` adapter.

This startup check is necessary but not proof that every process, DNS protocol, IPv6 connection, or Zapret strategy follows the intended path. It does not replace a Windows live TUN and cleanup smoke test. No second TUN was started while another VPN adapter and default route were active on the development host.
