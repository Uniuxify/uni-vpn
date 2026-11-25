import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/tun_readiness_io.dart';

void main() {
  const ready =
      '{"up":true,"hasDefaultRoute":true,"bestRouteInterface":"uni-vpn","dnsServers":["1.1.1.1","8.8.8.8"]}';

  test(
    'TUN readiness requires its own selected default route and DNS',
    () async {
      final verifier = WindowsTunReadiness(
        attempts: 1,
        readSnapshot: (_) async => ready,
      );
      await verifier.verify();
      for (final (snapshot, message) in [
        (
          ready.replaceFirst('"up":true', '"up":false'),
          'adapter is missing or down',
        ),
        (
          ready.replaceFirst('"uni-vpn"', '"other-vpn"'),
          'selected another adapter',
        ),
        (
          ready.replaceFirst('"uni-vpn"', '""'),
          'no IPv4 route to the DNS probe',
        ),
        (
          ready.replaceFirst('"8.8.8.8"', '"9.9.9.9"'),
          'expected IPv4 DNS servers',
        ),
        (
          ready.replaceFirst(
            '"hasDefaultRoute":true',
            '"hasDefaultRoute":false',
          ),
          'no IPv4 default route',
        ),
        ('[]', 'Could not read the Windows TUN'),
        (
          ready.replaceFirst('"8.8.8.8"', 'false'),
          'Could not read the Windows TUN',
        ),
      ]) {
        final failed = WindowsTunReadiness(
          attempts: 1,
          readSnapshot: (_) async => snapshot,
        );
        await expectLater(
          failed.verify(),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              contains(message),
            ),
          ),
        );
      }
    },
  );

  test(
    'TUN readiness retries an invalid snapshot during adapter startup',
    () async {
      var attempts = 0;
      final verifier = WindowsTunReadiness(
        attempts: 2,
        readSnapshot: (_) async => ++attempts == 1 ? '{}' : ready,
      );
      await verifier.verify();
      expect(attempts, 2);
    },
  );

  final activeAdapter = Platform.environment['UNI_VPN_TUN_READONLY_ADAPTER'];
  test(
    'Windows reports an active TUN route and DNS through the read-only probe',
    () async {
      await WindowsTunReadiness(
        interfaceName: activeAdapter!,
        attempts: 1,
      ).verify();
    },
    skip: !Platform.isWindows || activeAdapter == null,
  );
}
