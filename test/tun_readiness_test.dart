import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/tun_readiness_io.dart';

void main() {
  const ready =
      '{"up":true,"hasDefaultRoute":true,"bestRouteInterface":"uni-vpn","secondaryDnsRouteInterface":"uni-vpn","hasIPv6DefaultRoute":true,"bestIPv6RouteInterface":"uni-vpn","dnsServers":["1.1.1.1","8.8.8.8"]}';

  test(
    'TUN readiness retries a timed-out route query during startup',
    () async {
      var attempts = 0;
      await WindowsTunReadiness(
        attempts: 2,
        readSnapshot: (_) async {
          if (++attempts == 1) {
            throw TimeoutException('TUN route check timed out.');
          }
          return ready;
        },
      ).verify();
      expect(attempts, 2);
    },
  );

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
    'TUN readiness requires IPv6 capture and rejects a competing route',
    () async {
      for (final (snapshot, message) in [
        (
          ready.replaceFirst(
            '"hasIPv6DefaultRoute":true',
            '"hasIPv6DefaultRoute":false',
          ),
          'no IPv6 default route',
        ),
        (
          ready.replaceFirst(
            '"bestIPv6RouteInterface":"uni-vpn"',
            '"bestIPv6RouteInterface":""',
          ),
          'no route to the IPv6',
        ),
        (
          ready.replaceFirst(
            '"bestIPv6RouteInterface":"uni-vpn"',
            '"bestIPv6RouteInterface":"other-vpn"',
          ),
          'another adapter for the IPv6',
        ),
      ]) {
        await expectLater(
          WindowsTunReadiness(
            attempts: 1,
            readSnapshot: (_) async => snapshot,
          ).verify(),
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

  test('TUN readiness rejects secondary DNS outside the adapter', () async {
    final tunneledElsewhere = ready.replaceFirst(
      '"secondaryDnsRouteInterface":"uni-vpn"',
      '"secondaryDnsRouteInterface":"other-vpn"',
    );
    await expectLater(
      WindowsTunReadiness(
        attempts: 1,
        readSnapshot: (_) async => tunneledElsewhere,
      ).verify(),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('secondary IPv4 DNS'),
        ),
      ),
    );
  });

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

  test(
    'Cancelling TUN readiness stops the owned Windows query before returning',
    () async {
      final cancellation = Completer<void>();
      final started = Completer<void>();
      var exits = 0;
      var launches = 0;
      var tracked = 0;
      final verifier = WindowsTunReadiness(
        startProcess: (_) async {
          launches++;
          final child = await Process.start('powershell.exe', [
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            'Start-Sleep -Seconds 30',
          ]);
          addTearDown(() async {
            child.kill();
            await child.exitCode.timeout(const Duration(seconds: 3));
          });
          unawaited(
            child.exitCode.then((_) {
              exits++;
            }),
          );
          started.complete();
          return child;
        },
      );
      final verification = verifier.verify(
        cancellation: cancellation,
        trackQuery: (process) {
          if (process != null) {
            tracked++;
          } else {
            expect(
              exits,
              1,
              reason: 'Retain the handle until the query exits.',
            );
            tracked--;
          }
        },
      );
      final checked = expectLater(
        verification.timeout(const Duration(seconds: 3)),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'Windows TUN readiness check cancelled.',
          ),
        ),
      );
      await started.future.timeout(const Duration(seconds: 2));
      cancellation.complete();
      await checked;
      expect(
        exits,
        1,
        reason: 'The query must exit before cancellation returns.',
      );
      expect(launches, 1, reason: 'Cancellation must not schedule a retry.');
      expect(tracked, 0);
    },
    skip: !Platform.isWindows,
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
