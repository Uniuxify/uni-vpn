import 'dart:async';
import 'dart:io';

typedef InstallerProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments,
);

class InstallerProcessRunner {
  InstallerProcessRunner({
    InstallerProcessStarter? start,
    this.runtimeLimit = const Duration(minutes: 3),
    this.cleanupLimit = const Duration(seconds: 3),
  }) : _start =
           start ??
           ((executable, arguments) => Process.start(executable, arguments)) {
    if (runtimeLimit <= Duration.zero || cleanupLimit <= Duration.zero) {
      throw ArgumentError('Installer deadlines must be positive.');
    }
  }

  final InstallerProcessStarter _start;
  final Duration runtimeLimit;
  final Duration cleanupLimit;
  _InstallerProcess? _active;
  bool _running = false;

  Future<int> run(
    String component,
    String executable,
    List<String> arguments, {
    Future<void> Function()? prepare,
    Future<void> Function()? cleanup,
  }) async {
    if (_running) {
      throw StateError('$component installation is already running.');
    }
    _running = true;
    try {
      await _stopActive(component);
      final Process process;
      try {
        await prepare?.call();
        process = await _start(executable, arguments);
      } catch (_) {
        throw StateError('Could not start the $component installer.');
      }
      final session = _InstallerProcess(process);
      _active = session;
      try {
        final exitCode = await session.finish().timeout(runtimeLimit);
        await session.cancelOutput();
        _active = null;
        return exitCode;
      } on TimeoutException {
        await _stopActive(component);
        throw TimeoutException(
          '$component installation timed out and was stopped.',
          runtimeLimit,
        );
      } catch (_) {
        await _stopActive(component);
        throw StateError('The $component installer process failed.');
      }
    } finally {
      try {
        if (_active == null) {
          try {
            await cleanup?.call();
          } catch (_) {
            throw StateError(
              'Could not clean up the temporary $component installer files.',
            );
          }
        }
      } finally {
        _running = false;
      }
    }
  }

  Future<void> _stopActive(String component) async {
    final session = _active;
    if (session == null) return;
    // Observe an already queued exit before deciding whether to signal again.
    await Future<void>.value();
    if (!session.exited) {
      session.process.kill();
      try {
        await session.exitCode.timeout(cleanupLimit);
      } on TimeoutException {
        throw StateError(
          '$component installer did not stop. Cleanup is incomplete. '
          'Retry the installation to finish cleanup before starting another one.',
        );
      }
    }
    await session.cancelOutput();
    _active = null;
  }
}

class _InstallerProcess {
  _InstallerProcess(this.process) {
    exitCode = process.exitCode.then((value) {
      exited = true;
      return value;
    });
  }

  final Process process;
  late final Future<int> exitCode;
  bool exited = false;
  StreamSubscription<List<int>>? _stdout;
  StreamSubscription<List<int>>? _stderr;

  Future<int> finish() async {
    _stdout = process.stdout.listen((_) {});
    final stdoutDone = _stdout!.asFuture<void>();
    _stderr = process.stderr.listen((_) {});
    final stderrDone = _stderr!.asFuture<void>();
    final results = await Future.wait<Object?>([
      exitCode,
      stdoutDone,
      stderrDone,
    ], eagerError: true);
    return results.first as int;
  }

  Future<void> cancelOutput() async {
    await _stdout?.cancel();
    await _stderr?.cancel();
  }
}
