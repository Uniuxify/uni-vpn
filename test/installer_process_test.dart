import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/installer_process_io.dart';
import 'package:uni_vpn_client/application/xray_installer_io.dart';
import 'package:uni_vpn_client/application/zapret_manager_io.dart';
import 'package:uni_vpn_client/domain/zapret_release.dart';
import 'package:http/testing.dart';

class _ProcessStub implements Process {
  _ProcessStub({int? code, this.stopOnKill = true, Stream<List<int>>? stdout})
    : _stdout = stdout ?? const Stream.empty() {
    if (code != null) exited.complete(code);
  }
  final exited = Completer<int>();
  final bool stopOnKill;
  final Stream<List<int>> _stdout;
  int kills = 0;
  @override
  Future<int> get exitCode => exited.future;
  @override
  Stream<List<int>> get stdout => _stdout;
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    kills++;
    if (stopOnKill && !exited.isCompleted) exited.complete(-1);
    return stopOnKill;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final component in ['Xray', 'Zapret']) {
    test('$component adapter timeout removes only its stopped installer script', () async {
      final support = await Directory.systemTemp.createTemp(
        'uni-vpn-installer-adapter-',
      );
      final process = _ProcessStub();
      List<String> launchedArguments = [];
      String? scriptPath;
      String? scriptText;
      try {
        final old = File(
          '${support.path}/${component.toLowerCase()}/previous/.verified-release',
        );
        await old.parent.create(recursive: true);
        await old.writeAsString('prior-version');
        final runner = InstallerProcessRunner(
          runtimeLimit: const Duration(milliseconds: 10),
          cleanupLimit: const Duration(milliseconds: 100),
          start: (executable, arguments) async {
            launchedArguments = arguments;
            scriptPath = arguments[arguments.indexOf('-File') + 1];
            scriptText = await File(scriptPath!).readAsString();
            return process;
          },
        );
        final Future<void> installation;
        if (component == 'Xray') {
          installation = WindowsXrayInstaller(
            processRunner: runner,
            supportDirectory: () async => support,
          ).install();
        } else {
          final client = MockClient(
            (_) async => throw StateError(
              'No network request is permitted in this test.',
            ),
          );
          addTearDown(client.close);
          final manager = WindowsZapretManager(
            client: client,
            processRunner: runner,
            supportDirectory: () async => support,
          );
          installation = manager.install(
            ZapretRelease(version: '1.10.4', sha256: '0' * 64),
          );
        }
        await expectLater(installation, throwsA(isA<TimeoutException>()));
        expect(process.kills, 1);
        expect(process.exited.isCompleted, isTrue);
        expect(
          launchedArguments,
          containsAll([
            '-NonInteractive',
            '-WindowStyle',
            'Hidden',
            '-File',
            '-DestinationRoot',
          ]),
        );
        expect(scriptText, contains('Invoke-WebRequest'));
        expect(scriptPath, isNotNull);
        expect(await File(scriptPath!).exists(), isFalse);
        expect(await old.readAsString(), 'prior-version');
      } finally {
        await support.delete(recursive: true);
      }
    }, skip: !Platform.isWindows);
  }

  test(
    'Installer refuses overlap even while process launch is pending',
    () async {
      final entered = Completer<void>();
      final gate = Completer<Process>();
      var launches = 0;
      final runner = InstallerProcessRunner(
        start: (_, _) {
          launches++;
          entered.complete();
          return gate.future;
        },
      );
      final first = runner.run('Test', 'unused', []);
      await entered.future;
      await expectLater(runner.run('Test', 'unused', []), throwsStateError);
      expect(launches, 1);
      gate.complete(_ProcessStub(code: 7));
      expect(await first, 7);
    },
  );

  test('Installer retry cleans the retained handle before another launch', () async {
    final stalled = _ProcessStub(stopOnKill: false);
    var launches = 0;
    var preparations = 0;
    var cleanups = 0;
    final runner = InstallerProcessRunner(
      start: (_, _) async => ++launches == 1 ? stalled : _ProcessStub(code: 0),
      runtimeLimit: const Duration(milliseconds: 10),
      cleanupLimit: const Duration(milliseconds: 10),
    );
    final incomplete = throwsA(
      isA<StateError>().having(
        (error) => error.message,
        'message',
        contains('Cleanup is incomplete'),
      ),
    );
    await expectLater(
      runner.run(
        'Test',
        'unused',
        [],
        cleanup: () async {
          cleanups++;
        },
      ),
      incomplete,
    );
    await expectLater(
      runner.run(
        'Test',
        'unused',
        [],
        prepare: () async {
          preparations++;
        },
      ),
      incomplete,
    );
    expect(
      launches,
      1,
      reason: 'A stalled prior installer must prevent a second process.',
    );
    expect(
      preparations,
      0,
      reason:
          'Do not overwrite files used by an installer that has not stopped.',
    );
    expect(
      cleanups,
      0,
      reason:
          'Do not delete files while the retained installer is still running.',
    );
    stalled.exited.complete(1);
    expect(
      await runner.run(
        'Test',
        'unused',
        [],
        prepare: () async {
          preparations++;
        },
        cleanup: () async {
          cleanups++;
        },
      ),
      0,
    );
    expect(launches, 2);
    expect(preparations, 1);
    expect(cleanups, 1);
    expect(stalled.kills, 2);
  });

  test(
    'Installer stream errors stop its process and hide raw error details',
    () async {
      final process = _ProcessStub(
        stdout: Stream.error(StateError('PRIVATE-OUTPUT')),
      );
      final runner = InstallerProcessRunner(start: (_, _) async => process);
      await expectLater(
        runner.run('Test', 'unused', []),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            allOf(
              contains('process failed'),
              isNot(contains('PRIVATE-OUTPUT')),
            ),
          ),
        ),
      );
      expect(process.kills, 1);
      expect(process.exited.isCompleted, isTrue);
    },
  );

  test(
    'Installer launch errors hide arguments and allow a subsequent retry',
    () async {
      var launches = 0;
      final runner = InstallerProcessRunner(
        start: (_, _) async {
          if (++launches == 1) {
            throw ProcessException('private.exe', [
              'PRIVATE-ARGUMENT',
            ], 'PRIVATE-ERROR');
          }
          return _ProcessStub(code: 0);
        },
      );
      await expectLater(
        runner.run('Test', 'unused', []),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'Could not start the Test installer.',
          ),
        ),
      );
      expect(await runner.run('Test', 'unused', []), 0);
      expect(launches, 2);
    },
  );

  test(
    'Installer drains both real output pipes and preserves a nonzero exit',
    () async {
      final runner = InstallerProcessRunner(
        runtimeLimit: const Duration(seconds: 10),
      );
      expect(
        await runner.run('Test', 'powershell.exe', [
          '-NoProfile',
          '-NonInteractive',
          '-WindowStyle',
          'Hidden',
          '-Command',
          "[Console]::Out.Write(('x' * 131072)); [Console]::Error.Write(('y' * 131072)); exit 7",
        ]),
        7,
      );
    },
    skip: !Platform.isWindows,
  );

  test(
    'Installer timeout waits for its real process to stop and leaves unrelated processes alive',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'uni-vpn-installer-lifecycle-',
      );
      Process? owned;
      Process? control;
      try {
        control = await Process.start('powershell.exe', [
          '-NoProfile',
          '-NonInteractive',
          '-WindowStyle',
          'Hidden',
          '-Command',
          'Start-Sleep -Seconds 30',
        ]);
        control.stdout.drain<void>();
        control.stderr.drain<void>();
        var controlExited = false;
        control.exitCode.then((_) => controlExited = true);
        final runner = InstallerProcessRunner(
          runtimeLimit: const Duration(milliseconds: 250),
          cleanupLimit: const Duration(seconds: 2),
          start: (executable, arguments) async {
            owned = await Process.start(
              executable,
              arguments,
              environment: {'UNI_VPN_INSTALLER_TEST': root.path},
            );
            final ready = File('${root.path}/ready.txt');
            for (var i = 0; i < 80 && !await ready.exists(); i++) {
              await Future<void>.delayed(const Duration(milliseconds: 50));
            }
            expect(
              await ready.exists(),
              isTrue,
              reason:
                  'The fixture must really be running before timing it out.',
            );
            return owned!;
          },
        );
        await expectLater(
          runner.run('Test', 'powershell.exe', [
            '-NoProfile',
            '-NonInteractive',
            '-WindowStyle',
            'Hidden',
            '-Command',
            r"Set-Content -LiteralPath (Join-Path $env:UNI_VPN_INSTALLER_TEST 'ready.txt') -Value 'ready'; Start-Sleep -Milliseconds 1000; Set-Content -LiteralPath (Join-Path $env:UNI_VPN_INSTALLER_TEST 'late.txt') -Value 'late'",
          ]),
          throwsA(
            isA<TimeoutException>().having(
              (error) => error.message,
              'message',
              contains('was stopped'),
            ),
          ),
        );
        expect(
          await owned!.exitCode.timeout(const Duration(milliseconds: 100)),
          isNot(0),
          reason: 'The fixture would exit successfully after its late write if it were left running.',
        );
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        expect(await File('${root.path}/late.txt').exists(), isFalse);
        expect(controlExited, isFalse);
      } finally {
        owned?.kill();
        control?.kill();
        if (owned != null) {
          await owned!.exitCode.timeout(const Duration(seconds: 3));
        }
        if (control != null) {
          await control.exitCode.timeout(const Duration(seconds: 3));
        }
        await root.delete(recursive: true);
      }
    },
    skip: !Platform.isWindows,
    timeout: const Timeout(Duration(seconds: 20)),
  );
}
