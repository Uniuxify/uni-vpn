# Uni VPN Client for Windows: development preview

This is an unsigned Windows x64 development build. Development-machine TUN and Zapret coexistence checks have passed. The build and portable startup checks have run on Windows 11 Pro x64, build 26200. The minimum supported Windows version and clean-machine compatibility remain unverified. The source repository tracks DNS, IPv6, and system-tunnel evidence in `docs/TESTING.md`.

## Start

The app requires the Microsoft Visual C++ v14 Redistributable for x64. The archive omits the runtime, so install it first if your machine lacks a current x64 version. [Microsoft Visual C++ Redistributable downloads](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist#latest-supported-redistributable-version)

For a local build, open the unpacked directory beside the ZIP in `releases/current/`. If you received a ZIP, extract the entire archive into a writable directory. Keep the executable, DLL files, `data`, and `xray` directories together. Open `uni_vpn_client.exe` and approve the Windows elevation prompt before the window opens. A standard account may need administrator credentials. Declining the prompt leaves the application closed. System TUN and Zapret require these privileges.

1. In **Settings**, import a VLESS + REALITY link or an HTTPS subscription. The app verifies and uses the bundled Xray core on first launch. If it cannot verify the bundled or locally installed copy, Settings offers **Install verified Xray core**.
2. For Zapret paths, go to **Settings → Zapret** and select **Install verified release**. Choose a strategy, or disconnect and select **Test all strategies**. Expand a strategy to see individual HTTPS, TLS, and ping results. Discord voice and YouTube playback require separate checks.
3. In **Routing**, use the **Default** control to choose the exit for **Other** and configure any specific paths. Disconnect other VPNs before testing system TUN.
4. Use **Connect** on Home to activate the policy. **Disconnect** stops the components started by Uni VPN. If cleanup fails, use **Retry cleanup**.

The **Versions** card shows the application version and the versions of installed components. Each application build uses its own pins. Older component packages stay available for older builds.

While connected, open **Settings → Traffic logs → View live logs** to see Xray's selected routes. The viewer keeps recent destinations and routes in memory while open. Use **Show time** to display the local date and time to the minute.

Profiles and subscription credentials are stored with Windows secure storage. Policy and downloaded components use the application support directory. Deleting the extracted application does not delete this saved state.

## Components and notices

The archive includes the application's MIT license in `LICENSE` and Flutter's compressed dependency notices in `data/flutter_assets/NOTICES.Z`. The application source and locked dependencies are available in the project repository. The bundled Xray v26.10.31 and Wintun are unmodified and include `LICENSE` and `LICENSE-Wintun` next to the executable. The release's rule databases are from Xray-rules-dat. Zapret is downloaded from its pinned official release in Settings. [Xray source at v26.10.31](https://github.com/XTLS/Xray-core/tree/v26.10.31) [Upstream asset sources](https://github.com/XTLS/Xray-core/blob/v26.10.31/.github/workflows/scheduled-assets-update.yml) [Rule data source and licenses](https://github.com/XTLS/Xray-rules-dat)

`manifest.json` lists the size and SHA-256 of each packaged file except the manifest itself. The adjacent `.zip.sha256` file checks archive integrity but is not a signature or independent proof of publisher identity. No code signing, automatic application update, installer, or uninstall flow is provided yet.

From a checkout of the repository, verify the archive against its adjacent checksum and its embedded file manifest before extracting it:

```powershell
powershell -NoProfile -File scripts/verify-windows-package.ps1 -ArchivePath 'C:\Downloads\uni-vpn-client-0.1.0+1-windows-x64-dev.zip'
```
