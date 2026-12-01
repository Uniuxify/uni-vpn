import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../domain/core_diagnostic.dart';
import 'traffic_log.dart';

abstract interface class CoreDiagnosticSource {
  CoreDiagnostics get coreDiagnostics;
}

/// Projects core output into diagnostic categories and optional route records.
class CoreDiagnostics extends ChangeNotifier {
  static const maxLineBytes = 8192;
  static const maxCount = 999999;
  final _entries = <CoreIssue, CoreDiagnostic>{};
  final trafficLog = TrafficLog();
  Timer? _notification;
  bool _disposed = false;
  int _generation = 0;

  void startAttempt() {
    _generation++;
    clear();
    trafficLog.clear();
  }

  List<CoreDiagnostic> get entries {
    final values = _entries.values.toList()
      ..sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
    return List.unmodifiable(values);
  }

  void clear() {
    _notification?.cancel();
    _notification = null;
    _entries.clear();
    if (!_disposed) notifyListeners();
  }

  void add(CoreIssue issue) {
    if (_disposed) return;
    final previous = _entries[issue]?.count ?? 0;
    _entries[issue] = CoreDiagnostic(
      issue: issue,
      count: previous < maxCount ? previous + 1 : maxCount,
      lastSeen: DateTime.now().toUtc(),
    );
    _notification ??= Timer(const Duration(milliseconds: 250), () {
      _notification = null;
      if (!_disposed) notifyListeners();
    });
  }

  Future<void> consume(Stream<List<int>> stream) async {
    final generation = _generation;
    final line = <int>[];
    var oversized = false;
    try {
      await for (final chunk in stream) {
        for (final byte in chunk) {
          if (byte == 10) {
            if (!oversized && generation == _generation) {
              recordLine(utf8.decode(line, allowMalformed: true));
            }
            line.clear();
            oversized = false;
          } else if (!oversized) {
            if (line.length == maxLineBytes) {
              line.clear();
              oversized = true;
            } else {
              line.add(byte);
            }
          }
        }
      }
      if (!oversized && line.isNotEmpty && generation == _generation) {
        recordLine(utf8.decode(line, allowMalformed: true));
      }
    } catch (_) {
      if (generation == _generation) add(CoreIssue.outputUnavailable);
    }
  }

  void recordLine(String raw) {
    if (_disposed || raw.length > maxLineBytes) return;
    trafficLog.record(raw);
    final text = raw.toLowerCase();
    final issue = switch (text) {
      _
          when text.contains('xtls rejected udp/443') ||
              text.contains('xudp rejected udp/443') =>
        CoreIssue.udp443Rejected,
      _
          when text.contains('connection refused') ||
              text.contains('actively refused') =>
        CoreIssue.connectionRefused,
      _
          when text.contains('no such host') ||
              text.contains('failed to lookup') ||
              text.contains('failed to resolve') =>
        CoreIssue.dnsFailure,
      _
          when text.contains('i/o timeout') ||
              text.contains('timed out') ||
              text.contains('context deadline exceeded') =>
        CoreIssue.connectionTimeout,
      _
          when text.contains('reality') &&
              (text.contains('failed') || text.contains('invalid')) =>
        CoreIssue.realityFailure,
      _
          when text.contains('tls') &&
              (text.contains('handshake failure') ||
                  text.contains('failed to verify certificate') ||
                  text.contains('handshake failed')) =>
        CoreIssue.tlsFailure,
      _
          when text.contains('network is unreachable') ||
              text.contains('host is unreachable') =>
        CoreIssue.networkUnreachable,
      _
          when text.contains('access is denied') ||
              text.contains('permission denied') =>
        CoreIssue.permissionDenied,
      _ when text.contains('failed to find an available destination') =>
        CoreIssue.transportFailure,
      _ when text.contains('core: xray') && text.contains('started') => null,
      _
          when text.contains('[warning]') ||
              text.contains('[error]') ||
              text.contains('failed to start:') =>
        CoreIssue.otherWarning,
      _ => null,
    };
    if (issue != null) add(issue);
  }

  @override
  void dispose() {
    _disposed = true;
    _notification?.cancel();
    trafficLog.dispose();
    super.dispose();
  }
}
