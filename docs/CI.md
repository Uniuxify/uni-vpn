# Continuous integration

## Windows

The workflow runs `flutter test integration_test/app_smoke_test.dart -d windows`. This launches the native runner with offline test state and isolated secure-storage keys. Close any open Uni VPN window before running the command locally, since Windows allows one Uni VPN instance per session.

`integration_test` is a development-only package supplied by the pinned Flutter SDK and maintained with Flutter under its BSD-style license. Its SDK testing dependencies and locked Dart support packages add no application runtime dependency. The Dart `file`, `process`, and `sync_http` packages use BSD-style licenses; `webdriver` uses Apache 2.0. These packages support the SDK test harness, not a browser feature in the product.

Native lifecycle tests also compile through CMake and run with CTest. They verify ordinary child cleanup and isolation on normal and forced parent exit without starting network components.

`.github/workflows/windows.yml` runs on pushes, pull requests, and manual dispatch. It uses Windows Server 2022 with the hosted Visual Studio toolchain. This is a build/test environment, not a statement of supported end-user Windows versions.

The workflow fetches the Flutter `3.50.1` tag into a shallow checkout and verifies that it points to revision `ae9b586f34a8443573f82ef57c3bf914a908cbf7`. It checks the version reported by Flutter before enforcing `pubspec.lock`. The first hosted run fetched only the commit and Flutter reported `0.0.0-unknown`, which stopped dependency resolution. The workflow also installs the SHA-256-pinned Xray and Zapret fixtures, analyzes, tests, builds the runner, and creates a development package. Bootstrap needs GitHub and Dart package network access. Tests run without a private subscription, VPS, system TUN, or an active Zapret driver.

The Xray contract checks validate configuration/geodata and a local loopback HTTP proxy without starting TUN. Private subscription tests and the optional existing-adapter check remain disabled. With the verified Zapret fixture, CI also checks the bundled strategies and host list cleanup without running WinDivert. Live system routing, Zapret coexistence, actual service behavior, and clean-machine UI checks remain manual release gates in `TESTING.md` and `WINDOWS_SMOKE.md`.

The Windows job runs the credential interruption check in two native runner processes under its own Windows account. It uses isolated secure-storage keys and confirms that a new process reads the prior committed state after the first process exits before pointer replacement.

The final step reads the embedded manifest from the packaged Release executable and requires `requireAdministrator` with UI access disabled. With a standard token, it also checks that Windows reports that elevation is required. With an administrator token, it starts the executable, measures portrait bounds and Flutter client coverage, then confirms a normal close.

The only external action is GitHub-maintained `actions/checkout` v4.2.2, pinned to its full commit SHA. Its purpose is source checkout; its MIT-licensed code runs in CI and is not distributed in the application. The workflow grants read-only repository access and disables persisted Git credentials. It does not publish, upload archives, sign binaries, or access repository secrets. Artifact publication can be added after the remaining release gates are resolved.

On 2026-12-01, the full hosted Windows workflow passed at `211ffee`. It exercised locked dependency resolution, local integration tests, the native UI and secure-storage checks, and verification of the packaged runner. [Successful GitHub Actions run](https://github.com/Uniuxify/uni-vpn/actions/runs/46538037408)

## Android

`.github/workflows/android.yml` uses an Ubuntu 24.04 runner and the same Flutter bootstrap as Windows. It installs the Android 36 platform, build tools 36.0.0, JDK 21 from the runner image, NDK 28.2.13676358, and CMake 3.22.1. The Gradle wrapper checks the pinned distribution checksum. The build uses the locked Dart dependencies and verifies the pinned libXray and rule data before packaging. [Gradle distribution checksums](https://gradle.org/release-checksums/) [Hosted runner image](https://github.com/actions/runner-images/blob/main/images/ubuntu/Ubuntu2404-Readme.md)

The job analyzes source, builds the debug-signed APK, verifies its Android signature, and checks that it includes Flutter and Xray libraries for arm64-v8a, armeabi-v7a, and x86_64. It independently hashes GeoIP and GeoSite inside the APK. It then checks geodata validation and the Route Inspector on an Android 16 x86_64 emulator. The job uses Android SDK tooling and does not need a private subscription or a VPS.

Local verification checked the shared Flutter bootstrap against the pinned Git tag, built a debug APK, and passed the package verifier with Android Build Tools 36.0.0. Two modified APKs had valid test signatures. The verifier rejected one for a missing arm64 Xray library and the other for a changed GeoSite hash. The original APK passed again.

The first hosted Android job reached dependency installation. PowerShell on Ubuntu treated the temporary libXray download as hidden and failed to resolve it with `Get-Item`. The installer now uses a unique visible temporary filename and retains the archive and AAR checksum checks. [Initial Android job](https://github.com/Uniuxify/uni-vpn/actions/runs/46652939081/job/142661662719)

At `47c0f58`, the full hosted Windows job passed, including the packaged startup check. The hosted Android job built and verified the APK, then its emulator process exited with an illegal instruction before running the integration tests. The workflow requests SwiftShader explicitly, disables Vulkan, and shows emulator output if the tests fail. [Windows run](https://github.com/Uniuxify/uni-vpn/actions/runs/46653881197) [Android run](https://github.com/Uniuxify/uni-vpn/actions/runs/46653880517)

At `593c1c5`, the hosted Android job passed the verified build and both embedded-Xray geodata tests on an Android 16 emulator. The Windows job passed the unit and local integration tests, then failed in the native graph persistence check. The check read the saved policy before the node-position write completed. [Android run](https://github.com/Uniuxify/uni-vpn/actions/runs/46655396382) [Windows graph test failure](https://github.com/Uniuxify/uni-vpn/actions/runs/46655396427/job/142670337613#step:12:40)

The graph test now waits for the controller's save to finish before loading the policy or reconnecting a path. On the local Android emulator, adding a temporary delay to the shared persistence fixture reproduced the missing saved position with the previous wait. The same test and delay passed with the new wait. The active Windows app held its normal instance lock, so the Windows-native repeat runs in CI.

For an Android release, also run the separate tunnel and physical-device checks. Approval for VPN consent, traffic through Direct, Block, and VLESS + REALITY, and connectivity restoration need device evidence. [Android test procedures](ANDROID.md)
