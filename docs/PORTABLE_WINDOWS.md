# Uni VPN Client for Windows: development preview

This is an unsigned Windows x64 development build. Development-machine TUN and Zapret coexistence checks have passed. Clean-machine compatibility, IPv6 egress, DNS leak behavior, and Discord voice still require verification.

## Start

Extract the entire archive into a writable directory. Keep the executable, DLL files, and `data` directory together. Run `uni_vpn_client.exe` to edit profiles and routing. System TUN and Zapret operations currently require running the application as administrator. If Windows reports a missing Visual C++ runtime DLL, install the Microsoft Visual C++ Redistributable for x64 from Microsoft's official distribution.

In Settings, install the verified Xray core, then import your VLESS + REALITY link or HTTPS subscription. In Routing, choose the **Other** exit and configure specific paths. Disconnect another VPN before testing system TUN. Use the central Connect control to activate the policy. Disconnect stops app-managed components. On cleanup failure, use Retry cleanup and record the error.

When multiple verified Zapret releases are installed, use **Settings → Zapret version** while disconnected to return to an earlier release. Choose a strategy if the selected version does not contain the saved name. The active version is restored when the application restarts.

While connected, open **Settings → Traffic logs → View live logs** to see Xray's selected routes. The viewer keeps recent destinations and routes in memory while open. Use **Show time** to display the local date and time to the minute.

Profiles and subscription credentials are stored with Windows secure storage. Policy and downloaded components use the application support directory. Deleting the extracted application does not delete this saved state.

## Components and notices

The archive includes Flutter's generated dependency notices at `data/flutter_assets/NOTICES.Z`. They are compressed text; the application source and locked dependencies are available in the project repository. Xray and Zapret are downloaded separately through Settings and are not bundled in this archive. Their provenance, pinned versions, and license references are documented in the repository README and installer scripts. The application source license is pending selection; do not publish this preview as a licensed open-source release until it is supplied.

`manifest.json` lists the size and SHA-256 of each packaged file except the manifest itself. The adjacent `.zip.sha256` file checks archive integrity but is not a signature or independent proof of publisher identity. No code signing, automatic application update, installer, or uninstall flow is provided yet.

From a checkout of the repository, verify the archive against its adjacent checksum and its embedded file manifest before extracting it:

```powershell
powershell -NoProfile -File scripts/verify-windows-package.ps1 -ArchivePath 'C:\Downloads\uni-vpn-client-0.1.0+1-windows-x64-dev.zip'
```
