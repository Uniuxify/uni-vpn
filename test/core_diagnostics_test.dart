import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/core_diagnostics.dart';
import 'package:uni_vpn_client/domain/core_diagnostic.dart';

void main() {
  test('Core output becomes fixed summaries without retaining private content', () async {
    final diagnostics = CoreDiagnostics();
    addTearDown(diagnostics.dispose);
    const cases = {
      'XTLS rejected UDP/443 traffic': CoreIssue.udp443Rejected,
      'connectex: No connection could be made because the target machine actively refused it.':
          CoreIssue.connectionRefused,
      'i/o timeout': CoreIssue.connectionTimeout,
      'failed to resolve ip': CoreIssue.dnsFailure,
      'REALITY: failed to verify certificate': CoreIssue.realityFailure,
      'remote error: tls: handshake failure': CoreIssue.tlsFailure,
      'network is unreachable': CoreIssue.networkUnreachable,
      'Access is denied.': CoreIssue.permissionDenied,
      'failed to find an available destination': CoreIssue.transportFailure,
      '[Warning] unexpected failure': CoreIssue.otherWarning,
    };
    final text = [
      '[Warning] core: Xray 26.10.31 started',
      'credential-DO-NOT-RETAIN',
      for (final message in cases.keys)
        '$message credential-DO-NOT-RETAIN vless://private@example.test',
    ].join('\r\n');
    // Individual bytes exercise split lines and the final unterminated line.
    await diagnostics.consume(
      Stream.fromIterable([
        for (final byte in utf8.encode(text)) [byte],
      ]),
    );
    expect(
      diagnostics.entries.map((event) => event.issue).toSet(),
      cases.values.toSet(),
    );
    expect(diagnostics.entries.length, cases.length);
    for (final event in diagnostics.entries) {
      expect(event.count, 1);
      expect(event.lastSeen.isUtc, isTrue);
      expect(event.issue.message, isNot(contains('DO-NOT-RETAIN')));
      expect(event.issue.message, isNot(contains('private@example.test')));
    }
  });

  test(
    'Oversized and malformed core lines are bounded and framing recovers',
    () async {
      final diagnostics = CoreDiagnostics();
      addTearDown(diagnostics.dispose);
      await diagnostics.consume(
        Stream.fromIterable([
          utf8.encode('x' * CoreDiagnostics.maxLineBytes),
          utf8.encode('i/o timeout\n'),
          [0xff, 0xfe, ...utf8.encode('connection refused\n')],
        ]),
      );
      expect(diagnostics.entries.map((event) => event.issue), [
        CoreIssue.connectionRefused,
      ]);
    },
  );

  test(
    'Core stream failures are safe and stdout/stderr remain independent',
    () async {
      final diagnostics = CoreDiagnostics();
      addTearDown(diagnostics.dispose);
      final stdout = StreamController<List<int>>();
      final stderr = StreamController<List<int>>();
      final reads = Future.wait([
        diagnostics.consume(stdout.stream),
        diagnostics.consume(stderr.stream),
      ]);
      stdout.add(utf8.encode('connection '));
      stderr.add(utf8.encode('i/o timeout\n'));
      stdout.add(utf8.encode('refused\n'));
      stderr.addError(StateError('private subscription URL'));
      await stdout.close();
      await stderr.close();
      await reads;
      expect(diagnostics.entries.map((event) => event.issue).toSet(), {
        CoreIssue.connectionRefused,
        CoreIssue.connectionTimeout,
        CoreIssue.outputUnavailable,
      });
    },
  );

  test(
    'Core counters and notifications are bounded and clear stays live',
    () async {
      final diagnostics = CoreDiagnostics();
      addTearDown(diagnostics.dispose);
      var notifications = 0;
      diagnostics.addListener(() => notifications++);
      for (var i = 0; i < CoreDiagnostics.maxCount + 1; i++) {
        diagnostics.add(CoreIssue.dnsFailure);
      }
      expect(diagnostics.entries.single.count, CoreDiagnostics.maxCount);
      expect(() => diagnostics.entries.clear(), throwsUnsupportedError);
      expect(
        notifications,
        0,
        reason: 'A burst must not rebuild the UI per line.',
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(notifications, 1);
      diagnostics.clear();
      expect(diagnostics.entries, isEmpty);
      expect(notifications, 2);
      await diagnostics.consume(Stream.value(utf8.encode('i/o timeout\n')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(diagnostics.entries.single.issue, CoreIssue.connectionTimeout);
      expect(notifications, 3);
    },
  );

  test('A new attempt ignores late output from the previous core', () async {
    final diagnostics = CoreDiagnostics();
    addTearDown(diagnostics.dispose);
    final old = StreamController<List<int>>();
    final read = diagnostics.consume(old.stream);
    diagnostics.add(CoreIssue.dnsFailure);
    diagnostics.startAttempt();
    old.add(utf8.encode('connection refused\n'));
    await old.close();
    await read;
    expect(diagnostics.entries, isEmpty);
    await diagnostics.consume(Stream.value(utf8.encode('i/o timeout\n')));
    expect(diagnostics.entries.single.issue, CoreIssue.connectionTimeout);
  });
}
