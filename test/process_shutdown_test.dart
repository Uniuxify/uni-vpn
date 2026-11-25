import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/process_shutdown_io.dart';

class _StalledProcess implements Process {
  final exited = Completer<int>();
  int kills = 0;
  @override
  Future<int> get exitCode => exited.future;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    kills++;
    return false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'Shutdown timeout is visible and the same handle can be retried',
    () async {
      final process = _StalledProcess();
      await expectLater(
        stopOwnedProcess(
          process,
          'Xray',
          timeout: const Duration(milliseconds: 10),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Cleanup is incomplete'),
          ),
        ),
      );
      expect(process.kills, 1);
      process.exited.complete(1);
      await stopOwnedProcess(process, 'Xray');
      expect(process.kills, 2);
    },
  );

  test(
    'Shutdown waits for a real owned child to exit',
    () async {
      final process = await Process.start('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        "[Console]::WriteLine('ready'); Start-Sleep -Seconds 60",
      ]);
      addTearDown(() => process.kill());
      process.stderr.drain<void>();
      expect(
        await process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first
            .timeout(const Duration(seconds: 10)),
        'ready',
      );
      var exited = false;
      process.exitCode.then((_) => exited = true);
      expect(exited, isFalse);
      await stopOwnedProcess(process, 'Test child');
      expect(exited, isTrue);
      expect(
        await process.exitCode.timeout(const Duration(seconds: 1)),
        isA<int>(),
      );
    },
    skip: !Platform.isWindows
        ? 'Windows child-process integration test.'
        : false,
  );
}
