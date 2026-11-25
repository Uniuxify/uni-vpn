import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/ip_address.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/route_inspector.dart';

void main() {
  test(
    'IP parsing matches platform bytes for IPv6 compression and embedded IPv4',
    () {
      for (final value in [
        '::',
        '::1',
        '2001:DB8::1234',
        '2001:db8:1:2:3:4:5:6',
        '::ffff:192.0.2.1',
        '192.0.2.1',
      ]) {
        expect(
          parseIpAddress(value),
          InternetAddress(value).rawAddress,
          reason: value,
        );
      }
      for (final value in [
        '1::2::3',
        ':::1',
        '1:2:3',
        '1:2:3:4:5:6:7:8:9',
        '1:2:3:4:5:6:7::8',
        'gggg::1',
        '::ffff:256.0.0.1',
        '1.2.3.4:5',
        'fe80::1%3',
      ]) {
        expect(parseIpAddress(value), isNull, reason: value);
      }
    },
  );
  test('IPv6 CIDR inspector respects prefix boundaries and canonical equivalent addresses', () {
    final path = createPath(
      name: 'IPv6',
      conditions: [const Condition(ConditionKind.cidr, '2001:db8:8000::/33')],
      exit: ExitKind.block,
      priority: 0,
    );
    final policy = RoutingPolicy(paths: [path]);
    expect(inspectRoute(policy, ip: '2001:db8:ffff::1').winner?.id, path.id);
    expect(inspectRoute(policy, ip: '2001:db8:7fff::1').winner, isNull);
    expect(inspectRoute(policy, ip: '192.0.2.1').winner, isNull);
    final exact = createPath(
      name: 'Exact',
      conditions: [const Condition(ConditionKind.ip, '2001:db8::1')],
      exit: ExitKind.direct,
      priority: 0,
    );
    expect(
      inspectRoute(
        RoutingPolicy(paths: [exact]),
        ip: '2001:0DB8:0:0:0:0:0:1',
      ).winner?.id,
      exact.id,
    );
    expect(ipInNetwork('::1', '::', 0), isTrue);
    expect(ipInNetwork('::2', '::1', 128), isFalse);
    expect(
      () => analyzePath(
        createPath(
          name: 'Invalid',
          conditions: [const Condition(ConditionKind.ip, '1:2:3')],
          exit: ExitKind.direct,
          priority: 0,
        ),
      ),
      throwsFormatException,
    );
  });
}
