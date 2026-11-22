# Test evidence and release gates

## Deterministic checks

Run `flutter analyze` and `flutter test`. The latter covers VLESS parsing, policy validation, route precedence, Xray configuration generation, subscription handling, the main UI journey, and an Xray configuration contract when the pinned executable is installed.

On 2026-11-22, each of the following test cases was run after a temporary source mutation and again after restoring the source. Every mutated run failed and every restored run passed:

| Test | Temporary defect |
| --- | --- |
| VLESS import keeps REALITY connection fields | Ignore the URI display name. |
| Graph rejects Zapret chained into VLESS | Disable the Zapret/direct compatibility check. |
| Graph rejects a processor after the exit | Disable the node-order check. |
| Xray rules preserve priority and domain plus IP AND matching | Reverse rule priority ordering. |
| Subscription accepts plain and base64 VLESS lists | Disable base64 decoding. |
| Subscription URL requires HTTPS and no embedded credentials | Permit non-HTTPS URLs. |
| Controller preserves profile identity on refresh | Replace a stable profile ID. |
| Subscription fetch rejects redirects | Allow a redirect response into the parser. |
| Subscription network errors do not disclose a secret URL | Place a secret token in the displayed error. |
| Main screen, graph editor, and saved path share one policy | Change the active path label. |
| Pinned Xray accepts generated configuration | Substitute an invalid TUN protocol. |
| Private subscription provides a usable configuration | Substitute an invalid TUN protocol and run the opt-in live test. |
| Health probe is local and uses VLESS | Route the probe through direct instead of the proxy. |
| Health probe rejects a policy without VLESS | Change the validation error type. |
| Pinned Xray accepts the health probe configuration | Substitute an invalid HTTP inbound protocol. |

## Optional live gate

Set `UNI_VPN_LIVE_TEST=1` and provide `secrets/subscription-url.txt` to fetch a real subscription and ask the pinned Xray executable to validate the resulting configuration. The URL and profile content must not appear in test output. This gate passed locally on 2026-11-22. Substituting an invalid TUN protocol made the live test fail; restoring it made the test pass again.

## Gates still required for Version 1

- Build the native Windows runner with the Visual Studio C++ workload.
- Run the app on Windows and verify connection, disconnection, route and DNS restoration, and failure recovery with the user's VPS.
- Verify Zapret strategy behavior, Discord voice/UDP, and YouTube access with and without Xray TUN active.
- Exercise the installed application through its UI in a Windows smoke test.
