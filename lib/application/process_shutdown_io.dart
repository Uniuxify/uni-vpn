import 'dart:async';
import 'dart:io';

/// Only the caller's process handle is terminated; never search by executable name.
Future<void> stopOwnedProcess(
  Process process,
  String component, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  process.kill();
  try {
    await process.exitCode.timeout(timeout);
  } on TimeoutException {
    throw StateError(
      '$component did not stop within ${timeout.inSeconds} seconds. '
      'Cleanup is incomplete. Retry Disconnect before reconnecting.',
    );
  }
}
