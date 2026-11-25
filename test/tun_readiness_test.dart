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
      for (final wrong in [
        ready.replaceFirst('"uni-vpn"', '"other-vpn"'),
        ready.replaceFirst('"8.8.8.8"', '"9.9.9.9"'),
        ready.replaceFirst('"hasDefaultRoute":true', '"hasDefaultRoute":false'),
      ]) {
        final failed = WindowsTunReadiness(
          attempts: 1,
          readSnapshot: (_) async => wrong,
        );
        await expectLater(failed.verify(), throwsStateError);
      }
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
