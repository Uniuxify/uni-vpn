import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'backend.dart';
import 'core_diagnostics.dart';

const androidTunnelChannel = MethodChannel('uni_vpn/android_tunnel');

class AndroidVpnBackend
    implements
        CancellableVpnBackend,
        ResumableVpnBackend,
        CoreDiagnosticSource {
  AndroidVpnBackend({
    this.channel = androidTunnelChannel,
    this.pollInterval = const Duration(milliseconds: 300),
  });

  final MethodChannel channel;
  final Duration pollInterval;
  @override
  final coreDiagnostics = CoreDiagnostics();
  final _exits = StreamController<String>.broadcast();
  final _disconnects = StreamController<void>.broadcast();
  Timer? _monitor;
  bool _checking = false;
  bool _cancelled = false;
  int _attempt = 0;

  @override
  Stream<String> get unexpectedExits => _exits.stream;

  @override
  Stream<void> get externalDisconnects => _disconnects.stream;

  @override
  void detach() {
    _monitor?.cancel();
    _monitor = null;
    unawaited(_exits.close());
    unawaited(_disconnects.close());
    coreDiagnostics.dispose();
  }

  @override
  Future<void> prepare() async {}

  Future<({String state, String? message})> _status() async {
    final attempt = _attempt;
    final reply = await channel.invokeMapMethod<String, Object?>('status');
    final state = reply?['state'];
    if (state is! String) {
      throw StateError('Android VPN status is unavailable.');
    }
    if (reply?['diagnostics'] case final List<Object?> lines
        when attempt == _attempt) {
      for (final line in lines.whereType<String>()) {
        coreDiagnostics.recordLine(line);
      }
    }
    return (state: state, message: reply?['message'] as String?);
  }

  Future<({String state, String? message})> _waitForSettled({
    bool cancellable = false,
  }) async {
    final deadline = Stopwatch()..start();
    while (deadline.elapsed < const Duration(seconds: 20)) {
      if (cancellable && _cancelled) {
        throw StateError('Android VPN startup cancelled.');
      }
      final current = await _status();
      if (current.state != 'starting' && current.state != 'stopping') {
        return current;
      }
      await Future<void>.delayed(pollInterval);
    }
    throw StateError('Android VPN service did not finish in time.');
  }

  @override
  Future<VpnSessionState> restoreSession() async {
    final current = await _waitForSettled();
    if (current.state == 'connected') {
      _startMonitor();
      return VpnSessionState.connected;
    }
    if (current.state == 'cleanupFailed') {
      return VpnSessionState.cleanupRequired;
    }
    return VpnSessionState.disconnected;
  }

  @override
  Future<void> connect(
    Map<String, Object?> configuration, {
    Future<void> Function()? beforeNetworking,
  }) async {
    _cancelled = false;
    _attempt++;
    coreDiagnostics.startAttempt();
    final config = jsonEncode(configuration);
    if (await channel.invokeMethod<bool>('validate', config) != true) {
      throw StateError('Xray rejected the Android routing configuration.');
    }
    if (_cancelled) throw StateError('Android VPN startup cancelled.');
    if (await channel.invokeMethod<bool>('consent') != true) {
      throw StateError('Android VPN permission was not granted.');
    }
    await beforeNetworking?.call();
    if (_cancelled) throw StateError('Android VPN startup cancelled.');
    await channel.invokeMethod<void>('start', config);
    final result = await _waitForSettled(cancellable: true);
    if (result.state != 'connected') {
      throw StateError(result.message ?? 'Android VPN did not connect.');
    }
    _startMonitor();
  }

  @override
  void cancelStartup() {
    _cancelled = true;
  }

  @override
  Future<void> disconnect() async {
    _monitor?.cancel();
    _monitor = null;
    await channel.invokeMethod<void>('stop');
    final result = await _waitForSettled();
    if (result.state != 'idle') {
      throw StateError(result.message ?? 'Android VPN did not disconnect.');
    }
  }

  void _startMonitor() {
    _monitor?.cancel();
    _monitor = Timer.periodic(const Duration(seconds: 1), (timer) async {
      if (_checking) return;
      _checking = true;
      try {
        final current = await _status();
        if (!identical(_monitor, timer)) return;
        if (current.state == 'connected' || current.state == 'stopping') return;
        _monitor = null;
        timer.cancel();
        if (current.state == 'idle') {
          _disconnects.add(null);
        } else {
          _exits.add(current.message ?? 'Android VPN stopped unexpectedly.');
        }
      } catch (_) {
        if (!identical(_monitor, timer)) return;
        _monitor = null;
        timer.cancel();
        _exits.add('Android VPN status is unavailable.');
      } finally {
        _checking = false;
      }
    });
  }
}
