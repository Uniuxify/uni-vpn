import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

class TrafficLogEntry {
  const TrafficLogEntry(this.timestamp, this.destination, this.route);

  final String timestamp;
  final String destination;
  final String route;

  // Xray's dispatcher logs the selected rule even for inbounds without access logs.
  static final _routed = RegExp(
    r'^(\d{4}/\d{2}/\d{2} \d{2}:\d{2}):\d{2}\.\d{6} '
    r'\[Info\] (?:\[\d+\] )?app/dispatcher: Hit route rule: '
    r'\[(default|route:\d+:[^\]\r\n]+|zapret:\d+)\] so taking detour '
    r'\[(direct|block|vless:[^\]\r\n]+)\] for '
    r'\[((?:tcp|udp):(?:\[[a-fA-F0-9:.]{2,45}\]|[a-zA-Z0-9_.-]{1,253}):\d{1,5})\]\r?$',
  );

  static TrafficLogEntry? parse(String line) {
    final match = _routed.firstMatch(line);
    if (match == null) return null;
    final exit = switch (match[3]) {
      'direct' => 'Direct',
      'block' => 'Block',
      _ => 'Proxy',
    };
    final route = match[2]!.startsWith('zapret:') ? 'Zapret → $exit' : exit;
    return TrafficLogEntry(match[1]!.replaceAll('/', '-'), match[4]!, route);
  }
}

class TrafficLog extends ChangeNotifier {
  static const capacity = 500;
  final _entries = Queue<TrafficLogEntry>();
  Timer? _refresh;
  bool _recording = false;

  List<TrafficLogEntry> get entries =>
      List.unmodifiable(_entries.toList(growable: false).reversed);

  void setRecording(bool enabled) {
    _recording = enabled;
    clear();
  }

  void record(String line) {
    if (!_recording) return;
    final entry = TrafficLogEntry.parse(line);
    if (entry == null) return;
    if (_entries.length == capacity) _entries.removeFirst();
    _entries.addLast(entry);
    _refresh ??= Timer(const Duration(milliseconds: 250), () {
      _refresh = null;
      notifyListeners();
    });
  }

  void clear() {
    _refresh?.cancel();
    _refresh = null;
    if (_entries.isEmpty) return;
    _entries.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _recording = false;
    _refresh?.cancel();
    _entries.clear();
    super.dispose();
  }
}
