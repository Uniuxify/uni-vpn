# Android development preview

The Android project uses the same Flutter Home, Routing, and Settings screens as Windows. It can import VLESS + REALITY keys and HTTPS subscriptions, save profiles through Android secure storage, and edit Direct, Block, and VLESS routes. Android starts from a separate local policy without the Windows presets. The connection control is disabled in this preview.

## Build

Install Flutter 3.50.1, Android Studio, the Android SDK, and a compatible JDK. The Flutter toolchain uses Android NDK `28.2.13676358`. Accept the Android SDK licenses and check that Flutter detects the Android toolchain.

```text
flutter doctor -v
flutter pub get --enforce-lockfile
flutter build apk --debug
```

The debug APK is written to `build/app/outputs/flutter-apk/app-debug.apk`. Install it with `adb install -r build/app/outputs/flutter-apk/app-debug.apk` on an Android emulator or a device with USB debugging. This build uses a development key.

## Verification

On Windows, `flutter analyze --no-pub` passed and `flutter test --no-pub` reported 211 passing tests and six opt-in skips. In an isolated copy, adding Windows route options to the Android TUN configuration failed the compiler test at `autoSystemRoutingTable`. Enabling the preview's power button failed the widget test because it invoked the backend. Both tests passed with the production code.

## Tunnel integration

Android's `VpnService` will own the TUN interface and provide its file descriptor to an embedded Xray core. The shared policy compiler already emits an Android TUN configuration without automatic Windows route, DNS, interface-binding, or WFP settings. The Android service must request consent, protect Xray's sockets from the tunnel, promote itself to a foreground service, and close the tunnel on Disconnect or revocation. The core integration also needs a pinned build and a real-device smoke test for Direct, Block, and VLESS egress. [Android VPN guide](https://developer.android.com/develop/connectivity/vpn) [Pinned Xray Android TUN support](https://github.com/XTLS/Xray-core/blob/v26.10.31/proxy/tun/README.md#android-support)
