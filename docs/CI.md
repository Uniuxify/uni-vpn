# Windows continuous integration

Native lifecycle tests also compile through CMake and run with CTest. They verify ordinary child cleanup and isolation on normal and forced parent exit without starting network components.

`.github/workflows/windows.yml` runs on pushes, pull requests, and manual dispatch. It uses Windows Server 2022 with the hosted Visual Studio toolchain. This is a build/test environment, not a statement of supported end-user Windows versions.

The workflow fetches Flutter revision `ae9b586f34a8443573f82ef57c3bf914a908cbf7` (the locally verified Flutter 3.50.1 / Dart 3.14.0 toolchain), enforces `pubspec.lock`, installs the SHA-256-pinned Xray archive, analyzes, tests, builds the runner, and creates a development package. Bootstrap needs GitHub and Dart package network access. Tests do not need a private subscription, VPS, system TUN, or Zapret driver.

The Xray contract checks validate configuration/geodata and a local loopback HTTP proxy without starting TUN. Private subscription tests and the optional existing-adapter check remain disabled. The package strategy test skips if the optional local Zapret package is absent; strategy compiler fixtures still run. Live system routing, Zapret coexistence, actual service behavior, and clean-machine UI checks remain manual release gates in `TESTING.md` and `WINDOWS_SMOKE.md`.

The only external action is GitHub-maintained `actions/checkout` v4.2.2, pinned to its full commit SHA. Its purpose is source checkout; its MIT-licensed code runs in CI and is not distributed in the application. The workflow grants read-only repository access and disables persisted Git credentials. It does not publish, upload archives, sign binaries, or access repository secrets. Artifact publication can be added after source licensing and release gates are resolved.

The hosted job has not yet been executed: this local repository has no configured Git remote. Local test and build results do not prove that the hosted image supplies all required C++/ATL components. Record and resolve its first actual run before requiring this check for merges. SDK byte-for-byte reproducibility and hosted image immutability are not guaranteed by this workflow.
