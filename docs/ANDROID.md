# Android development build

Android shares the Flutter Home, Routing, and Settings screens with Windows. It imports VLESS + REALITY keys and HTTPS subscriptions, stores credentials in Android secure storage, and uses a separate local routing policy with Direct, Block, and VLESS exits. It supports domain, IP, GeoSite, and GeoIP selectors.

## Build

Install Flutter 3.50.1, Android Studio, the Android SDK, and a compatible JDK. The Flutter build uses Android NDK `28.2.13676358` and CMake `3.22.1`. Accept the Android SDK licenses and use `flutter doctor -v` to check the toolchain.

```powershell
flutter pub get --enforce-lockfile
powershell -NoProfile -File scripts/install-android-xray.ps1
flutter build apk --debug
```

The installer checks the pinned release archive and the extracted AAR by SHA-256. Pass `-ArchivePath` to use a local copy of the same release archive. It also prepares the rule-data files from the pinned Xray-core Windows archive. Gradle verifies the AAR and both rule-data files by SHA-256 before packaging the native library and rule data into the APK. Run `flutter pub get --enforce-lockfile` at least once after checkout to generate the Android plugin registrant.

The debug APK uses the development signing key. To install it, enable USB debugging on a device or start an emulator, then run `adb install -r build/app/outputs/flutter-apk/app-debug.apk`.

Run `pwsh -File scripts/verify-android-apk.ps1 -ApkPath build/app/outputs/flutter-apk/app-debug.apk` to verify the APK signature, native libraries, and rule-data hashes. Set `ANDROID_HOME` or pass `-AndroidSdkDirectory` to locate Android Build Tools 36.0.0. [Android CI](CI.md#android)

## Tunnel

The Android activity requests system consent before starting the foreground `VpnService`. The service owns the IPv4 and IPv6 TUN interface and gives its file descriptor to embedded Xray. It protects Xray's outbound sockets from tunnel recapture and releases the interface on disconnect or revocation. To use Disconnect from the notification shade on Android 13 and later, enable Uni VPN notifications in Android's app settings. The Home control works with or without notification permission. The shared compiler uses Android TUN settings, with route and DNS setup handled by the service. [Android VPN guide](https://developer.android.com/develop/connectivity/vpn) [Android notification permission](https://developer.android.com/develop/ui/views/notifications/notification-permission) [Xray Android TUN support](https://github.com/XTLS/Xray-core/blob/v26.10.31/proxy/tun/README.md#android-support)

After starting Xray, the service waits for Android to publish the app's VPN addresses and both default routes. A timeout triggers cleanup and reports an error. This route check runs locally. Internet reachability and VLESS egress are separate release checks. [Android network state API](https://developer.android.com/reference/android/net/ConnectivityManager.NetworkCallback)

The build embeds the official libXray v26.10.31 Android release (MIT), which includes Xray-core (MPL 2.0). Its AAR contains arm64-v8a, armeabi-v7a, x86, and x86_64 binaries. [Official Android asset](https://github.com/XTLS/libXray/releases/expanded_assets/v26.10.31) [Bridge API and license](https://github.com/XTLS/libXray/blob/v26.10.31/README.md) [Xray-core license](https://github.com/XTLS/Xray-core/blob/v26.10.31/LICENSE)

Xray and the Route Inspector read the same bundled rule-data files from private app storage. Edit routing categories while disconnected so the embedded core can validate them before saving. Route Inspector evaluates the supported matching types locally and reports uncertain matches for unsupported semantics. [Rule data sources and licenses](https://github.com/XTLS/Xray-rules-dat)

## Verification

The local debug APK also passed `zipalign -c -P 16 4`. The loadable ELF segments in its ARM64 and x86-64 native libraries had alignment of at least 16 KiB, including the embedded libXray binaries. This is package evidence. Runtime behavior on a physical device with 16 KiB pages remains unverified.

On an Android 16 x86_64 emulator (API 36), denying the system consent prompt reported the denial and left the TUN address absent. With permission granted, the debug build reached Connected with the app's TUN address present. Disconnect returned Home to Disconnected and removed that address. Direct, Block, and VLESS + REALITY traffic still require end-to-end verification on a physical Android device.

The same emulator also verified system revocation in Android's VPN settings. Forget VPN stopped the foreground service, removed the TUN interface, and reported that Android revoked VPN permission. Reconnecting requested fresh consent. The earlier build omitted the notification permission and Android 16 hid the action. Declaring the permission and enabling the app's notifications exposed Disconnect in the notification shade. Pressing it stopped the service and removed TUN. Home Connect and Disconnect still worked after notifications were turned off again.

To run the packaged geodata check on an Android emulator or a disconnected test device, run `flutter test integration_test/android_geodata_test.dart -d <device-id>`. It loads the APK's rule data through embedded Xray and the Route Inspector without starting a tunnel or contacting a network endpoint.

The Android 16 x86_64 run confirmed that embedded Xray accepts the bundled `geosite:youtube` and `geoip:private` categories and rejects an unknown category. The inspector selected the category route for YouTube and a private IPv4 address, then returned the default exit for a public IPv4 address. In the mutation run, ignoring the core's negative validation result broke the expected `FormatException` assertion. Reading a nonexistent rule-data filename broke the inspector's winning-route assertion.

Settings opens the live traffic viewer for Direct, Block, Proxy, and classified Xray events. Parsed destinations are kept in memory while the viewer is open. The Android service transfers diagnostic output through an anonymous pipe with a short, bounded in-memory queue.

To verify the actual log stream, run `flutter test integration_test/android_traffic_log_test.dart -d <device-id> --dart-define=UNI_VPN_ANDROID_TUN_TEST=true` on a dedicated emulator or test device. Accept Android's VPN prompt if it appears. The test starts and stops a system VPN with a Block rule for a documentation-only address and expects its actual Xray route decision in the viewer's data source. On Android 16 x86_64, the test passed. Redirecting Xray's diagnostic output to `/dev/null` left the tunnel running and failed the Block assertion. Restoring the pipe made the test pass again.

To include an end-to-end Direct check on the emulator, serve a local HTTP fixture on the Windows host and set `UNI_VPN_ANDROID_HTTP_FIXTURE_PORT` in the test command. Create `uni-vpn-tun.txt` in a dedicated local directory with exactly the text `Uni VPN Android loopback fixture` and no trailing newline. Serve that directory with `python -m http.server 17862 --bind 127.0.0.1 --directory <directory>`. Append `--dart-define=UNI_VPN_ANDROID_HTTP_FIXTURE_PORT=17862` to the test command. The test connects to the emulator's host-loopback alias and expects the HTTP response and a Direct route record while Other is set to Block. Stop the temporary server after the test.

Both live checks passed on an Android 16 x86_64 emulator. Installing only `::/1` made Connect fail with the route-readiness error. Compiling the Direct rule to Block produced an empty HTTP response and failed the status assertion. The tests passed again with both defects removed.

For an offline VLESS + REALITY check, use Python 3.11 or newer on the Windows development host and run `python scripts/test-android-reality.py <emulator-id>`. The script verifies the pinned Windows Xray executable, creates a one-time REALITY profile, and runs the Direct, Block, and VLESS tests over the Android TUN. Accept the VPN consent prompt if it appears. The fixture binds to host loopback and serves one HTTP target. The response for the documentation-only VLESS destination can come only from the local Xray server. The temporary server stops and its configuration is removed on exit. Use only generated fixture profiles in Flutter test definitions.

The local Android 16 x86_64 run observed a Proxy decision and received HTTP 200 and the expected body over VLESS + REALITY with Vision. Replacing the outbound's REALITY public key with an invalid value produced an empty response and failed the HTTP status assertion. Restoring the key passed the original three-case run.

### Physical device release check

Use the APK built from the revision under test. Record the app revision, Android version, and connection type. On a dedicated device, start from a disconnected baseline and use an approved HTTPS IP-check endpoint. Import the authorized VLESS + REALITY profile in the app. Keep the subscription URL and profile secrets out of the report.

1. With the phone's other VPNs off, load the IP-check endpoint and record whether it is reachable. Compare the public IPv4 locally during later steps.
2. Start Uni VPN with Other set to Direct on a fresh installation. Deny Android's consent prompt and confirm the app reports that permission was denied and no VPN stays active. Retry, accept consent, then confirm the endpoint shows the baseline IPv4.
3. Disconnect. Add an exact-domain route for the test endpoint to Block and reconnect. Open View live logs in Settings before switching to the browser, then keep the viewer open in the background. In a fresh browser tab, confirm the endpoint fails and the viewer shows Block for the requested host. Confirm an unrelated known-good site still loads.
4. Disconnect. Change the test route to the VLESS + REALITY profile and reconnect. Open the viewer again and use a fresh browser tab. Confirm the endpoint reports the VPS IPv4 and the live log shows Proxy. Confirm an unrelated known-good site shows Direct in the log.
5. Disconnect, start a new connection, and cancel while it is starting. Confirm the phone returns to its baseline and retry from the Home button. Disconnect from Android's VPN notification or system settings, return to the app, and confirm the disconnected state and baseline IPv4.

Record which exits and lifecycle transitions were observed. A failed or unobserved step remains open for the tested revision.

On the Windows development host, `flutter analyze --no-pub` passed and `flutter test --no-pub --reporter expanded` reported 213 passes and six optional skips. Three isolated mutations verified that the Android tests fail when denial starts the service, pending startup ignores cancellation, or the Home control never reaches the backend. The affected assertions detected an unexpected native start, failure to settle after cancellation, and zero backend connect calls. All three tests passed after restoring the code.
