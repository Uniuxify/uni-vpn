import 'dart:async';

/// Samples one active connection; callers must stop it before replacing that connection.
class ConnectionMonitor {
  ConnectionMonitor({
    required this.probe,
    required this.onFailure,
    Stream<void>? ticks,
  }) {
    _subscription =
        (ticks ?? Stream<void>.periodic(const Duration(seconds: 30), (_) {}))
            .listen((_) => _check());
  }
  final Future<void> Function() probe;
  final void Function() onFailure;
  late final StreamSubscription<void> _subscription;
  bool _stopped = false;
  bool _checking = false;
  int _failures = 0;

  Future<void> _check() async {
    if (_stopped || _checking) return;
    _checking = true;
    try {
      await probe().timeout(const Duration(seconds: 25));
      _failures = 0;
    } catch (_) {
      if (!_stopped && ++_failures >= 3) {
        await stop();
        onFailure();
      }
    } finally {
      _checking = false;
    }
  }

  Future<void> stop() async {
    _stopped = true;
    await _subscription.cancel();
  }
}
