# Windows continuous integration

The workflow also runs `flutter test integration_test/app_smoke_test.dart -d windows`. This launches the native runner with offline test state and isolated secure-storage keys. Close any open Uni VPN window before running the command locally, since Windows allows one Uni VPN instance per session. Local execution passed in earlier runs. Hosted graphical-session behavior is still unverified.

`integration_test` is a development-only package supplied by the pinned Flutter SDK and maintained with Flutter under its BSD-style license. Its SDK testing dependencies and locked Dart support packages add no application runtime dependency. The Dart `file`, `process`, and `sync_http` packages use BSD-style licenses; `webdriver` uses Apache 2.0. These packages support the SDK test harness, not a browser feature in the product.

Native lifecycle tests also compile through CMake and run with CTest. They verify ordinary child cleanup and isolation on normal and forced parent exit without starting network components.

`.github/workflows/windows.yml` runs on pushes, pull requests, and manual dispatch. It uses Windows Server 2022 with the hosted Visual Studio toolchain. This is a build/test environment, not a statement of supported end-user Windows versions.

The workflow fetches the Flutter `3.50.1` tag into a shallow checkout and verifies that it points to revision `ae9b586f34a8443573f82ef57c3bf914a908cbf7`. It checks the version reported by Flutter before enforcing `pubspec.lock`. The first hosted run fetched only the commit and Flutter reported `0.0.0-unknown`, which stopped dependency resolution. The workflow also installs the SHA-256-pinned Xray and Zapret fixtures, analyzes, tests, builds the runner, and creates a development package. Bootstrap needs GitHub and Dart package network access. Tests run without a private subscription, VPS, system TUN, or an active Zapret driver.

The Xray contract checks validate configuration/geodata and a local loopback HTTP proxy without starting TUN. Private subscription tests and the optional existing-adapter check remain disabled. With the verified Zapret fixture, CI also checks the bundled strategies and host list cleanup without running WinDivert. Live system routing, Zapret coexistence, actual service behavior, and clean-machine UI checks remain manual release gates in `TESTING.md` and `WINDOWS_SMOKE.md`.

The Windows job runs the credential interruption check in two native runner processes under its own Windows account. It uses isolated secure-storage keys and confirms that a new process reads the prior committed state after the first process exits before pointer replacement.

The final step reads the embedded manifest from the packaged Release executable and requires `requireAdministrator` with UI access disabled. With a standard token, it also checks that Windows reports that elevation is required. With an administrator token, it starts the executable, measures portrait bounds and Flutter client coverage, then confirms a normal close.

The only external action is GitHub-maintained `actions/checkout` v4.2.2, pinned to its full commit SHA. Its purpose is source checkout; its MIT-licensed code runs in CI and is not distributed in the application. The workflow grants read-only repository access and disables persisted Git credentials. It does not publish, upload archives, sign binaries, or access repository secrets. Artifact publication can be added after the remaining release gates are resolved.

On 2026-12-01, the full hosted Windows workflow passed at `211ffee`. It exercised locked dependency resolution, local integration tests, the native UI and secure-storage checks, and verification of the packaged runner. [Successful GitHub Actions run](https://github.com/Uniuxify/uni-vpn/actions/runs/46538037408)
