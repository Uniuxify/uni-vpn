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

## Tunnel

The Android activity requests system consent before starting the foreground `VpnService`. The service owns the IPv4 and IPv6 TUN interface and gives its file descriptor to embedded Xray. It protects Xray's outbound sockets from tunnel recapture and releases the interface on disconnect or revocation. Its notification offers a Disconnect action. The shared compiler uses Android TUN settings, with route and DNS setup handled by the service. [Android VPN guide](https://developer.android.com/develop/connectivity/vpn) [Xray Android TUN support](https://github.com/XTLS/Xray-core/blob/v26.10.31/proxy/tun/README.md#android-support)

The build embeds the official libXray v26.10.31 Android release (MIT), which includes Xray-core (MPL 2.0). Its AAR contains arm64-v8a, armeabi-v7a, x86, and x86_64 binaries. [Official Android asset](https://github.com/XTLS/libXray/releases/expanded_assets/v26.10.31) [Bridge API and license](https://github.com/XTLS/libXray/blob/v26.10.31/README.md) [Xray-core license](https://github.com/XTLS/Xray-core/blob/v26.10.31/LICENSE)

Xray and the Route Inspector read the same bundled rule-data files from private app storage. Edit routing categories while disconnected so the embedded core can validate them before saving. Route Inspector evaluates the supported matching types locally and reports uncertain matches for unsupported semantics. [Rule data sources and licenses](https://github.com/XTLS/Xray-rules-dat)

## Verification

On an Android 16 x86_64 emulator (API 36), denying the system consent prompt reported the denial and left the TUN address absent. With permission granted, the debug build reached Connected with the app's TUN address present. Disconnect returned Home to Disconnected and removed that address. Direct, Block, and VLESS + REALITY traffic still require end-to-end verification on a physical Android device. Live traffic logs are still pending on Android.

To run the packaged geodata check on an Android emulator or a disconnected test device, run `flutter test integration_test/android_geodata_test.dart -d <device-id>`. It loads the APK's rule data through embedded Xray and the Route Inspector without starting a tunnel or contacting a network endpoint.

The Android 16 x86_64 run confirmed that embedded Xray accepts the bundled `geosite:youtube` and `geoip:private` categories and rejects an unknown category. The inspector selected the category route for YouTube and a private IPv4 address, then returned the default exit for a public IPv4 address. In the mutation run, ignoring the core's negative validation result broke the expected `FormatException` assertion. Reading a nonexistent rule-data filename broke the inspector's winning-route assertion.

On the Windows development host, `flutter analyze --no-pub` passed and `flutter test --no-pub --reporter expanded` reported 213 passes and six optional skips. Three isolated mutations verified that the Android tests fail when denial starts the service, pending startup ignores cancellation, or the Home control never reaches the backend. The affected assertions detected an unexpected native start, failure to settle after cancellation, and zero backend connect calls. All three tests passed after restoring the code.
