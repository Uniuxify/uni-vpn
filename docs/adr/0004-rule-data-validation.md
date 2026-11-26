# 0004: Validate geodata with the installed Xray core

Date: 2026-11-24

## Decision

Before saving a policy that references `geosite` or `geoip`, run the selected Xray executable in configuration-test mode against each referenced category. The test configuration contains only a direct outbound and one category rule. It contains no profile, subscription URL, TUN inbound, or network connection. Use the `geosite.dat` and `geoip.dat` beside that executable through `XRAY_LOCATION_ASSET`. Reject the policy if Xray rejects a category, leaving the previous policy saved.

## Reason

The category names and data format belong to the installed Xray release. A local regular expression can check syntax but cannot prove that a category exists in those data files. Xray's own configuration loader checks the referenced code in the corresponding data file. See the [Xray geodata loader](https://github.com/XTLS/Xray-core/blob/main/common/geodata/geodat_loader.go) and [routing documentation](https://xtls.github.io/config/routing.html).

## Consequences

- Editing a geodata rule requires an installed Xray core. The UI can direct the user to install the verified core in Settings.
- The test starts a short-lived Xray process but does not start traffic capture or change system routes. It has a 15-second timeout and is stopped on timeout.
- This validates category availability and configuration syntax. It does not prove that a particular domain or IP is in a category, or that the route will work under TUN.
- The initial data source is the geodata bundled with pinned Xray v26.10.31.
- Settings shows the selected source. The pinned label identifies the Xray archive release. A comparison executable uses adjacent files and carries no verified dataset version. Inspect route reports the source used by its category lookup. Independent dataset updates and rollback remain outside this decision.
