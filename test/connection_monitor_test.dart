import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/connection_monitor.dart';

void main() {
  test('Monitor requires consecutive failures, resets after success, and reports once', () async {
    final ticks = StreamController<void>();
    var fail = true;
    var reports = 0;
    final monitor = ConnectionMonitor(
      ticks: ticks.stream,
      probe: () async {
        if (fail) throw StateError('private probe details');
      },
      onFailure: () => reports++,
    );
    addTearDown(ticks.close);
    addTearDown(monitor.stop);
    Future<void> tick() async {
      ticks.add(null);
      await Future<void>.delayed(Duration.zero);
    }

    await tick();
    await tick();
    expect(reports, 0);
    fail = false;
    await tick();
    fail = true;
    await tick();
    await tick();
    expect(reports, 0);
    await tick();
    expect(reports, 1);
    await tick();
    expect(reports, 1);
  });

  test(
    'Monitor prevents overlapping probes and ignores completion after stop',
    () async {
      final ticks = StreamController<void>();
      final pending = Completer<void>();
      var probes = 0;
      var reports = 0;
      final monitor = ConnectionMonitor(
        ticks: ticks.stream,
        probe: () {
          probes++;
          if (probes <= 2) {
            return Future<void>.error(StateError('initial failure'));
          }
          return pending.future;
        },
        onFailure: () => reports++,
      );
      addTearDown(ticks.close);
      ticks.add(null);
      await Future<void>.delayed(Duration.zero);
      ticks.add(null);
      await Future<void>.delayed(Duration.zero);
      ticks.add(null);
      ticks.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(probes, 3);
      await monitor.stop();
      pending.completeError(StateError('late failure'));
      await Future<void>.delayed(Duration.zero);
      ticks.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(probes, 3);
      expect(reports, 0);
    },
  );
}
