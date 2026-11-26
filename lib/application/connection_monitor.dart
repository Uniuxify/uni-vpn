import 'dart:async';

/// Samples one active connection; callers must stop it before replacing that connection.
class ConnectionMonitor {
  ConnectionMonitor({
    required this.probe,
    required this.onFailure,
    Stream<void>? ticks,
    this._probeTimeout = const Duration(seconds: 25),
  }) {
    _subscription =
        (ticks ?? Stream<void>.periodic(const Duration(seconds: 30), (_) {}))
            .listen((_) => _check());
  }
  final Future<void> Function() probe;
  final void Function() onFailure;
  final Duration _probeTimeout;
  late final StreamSubscription<void> _subscription;
  bool _stopped = false;
  bool _probePending = false;
  bool _deadlineMissed = false;
  int _failures = 0;

  Future<void> _check() async {
    if (_stopped) return;
    if (_probePending) {
      if (_deadlineMissed) await _recordFailure();
      return;
    }
    _probePending = true;
    _deadlineMissed = false;
    try {
      // A deadline ends the sample, but the underlying operation still owns it.
      await Future<void>.sync(probe)
          .whenComplete(() {
            _probePending = false;
          })
          .timeout(
            _probeTimeout,
            onTimeout: () {
              _deadlineMissed = true;
              throw TimeoutException('Connection health sample timed out.');
            },
          );
      _failures = 0;
    } catch (_) {
      await _recordFailure();
    }
  }

  Future<void> _recordFailure() async {
    if (!_stopped && ++_failures >= 3) {
      await stop();
      onFailure();
    }
  }

  Future<void> stop() async {
    _stopped = true;
    await _subscription.cancel();
  }
}
