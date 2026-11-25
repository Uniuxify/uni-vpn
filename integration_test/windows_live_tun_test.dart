import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:uni_vpn_client/application/backend_io.dart';
import 'package:uni_vpn_client/application/subscription_client.dart';
import 'package:uni_vpn_client/application/windows_privileges.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/profile.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

// Use a separate process to exercise system routing without a proxy API.
Future<String> _publicIPv4() async {
  final response = await Process.run('curl.exe', [
    '--disable',
    '--ipv4',
    '--noproxy',
    '*',
    '--fail',
    '--silent',
    '--max-time',
    '12',
    'https://api.ipify.org',
  ]);
  final value = response.stdout.toString().trim();
  if (response.exitCode != 0 ||
      InternetAddress.tryParse(value)?.type != InternetAddressType.IPv4) {
    throw StateError(
      'Could not obtain the public IPv4 for the TUN smoke test.',
    );
  }
  return value;
}

// Only start on an ordinary physical route to avoid disturbing another tunnel.
Future<String> _physicalRouteIndex() async {
  const script = r'''
$ErrorActionPreference = 'Stop'
$best = Find-NetRoute -RemoteIPAddress '1.1.1.1' | Where-Object { $_.DestinationPrefix } | Select-Object -First 1
if (-not $best) { exit 1 }
$physical = @(Get-NetAdapter -Physical | Where-Object { $_.ifIndex -eq $best.InterfaceIndex -and $_.Status -eq 'Up' })
if ($physical.Count -ne 1) { exit 1 }
$best.InterfaceIndex
''';
  final result = await Process.run('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-WindowStyle',
    'Hidden',
    '-Command',
    script,
  ]);
  final index = result.stdout.toString().trim();
  if (result.exitCode != 0 || int.tryParse(index) == null) {
    throw StateError(
      'The IPv4 probe has no active physical route. Disconnect other VPNs and retry.',
    );
  }
  return index;
}

Future<VlessProfile> _loadProfile(File fixture) async {
  final subscription = SubscriptionClient();
  try {
    final profiles = await subscription.fetch(
      (await fixture.readAsString()).trim(),
    );
    return profiles.first;
  } catch (_) {
    throw StateError(
      'The private test subscription did not provide a VLESS profile.',
    );
  } finally {
    subscription.close();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final enabled = Platform.environment['UNI_VPN_LIVE_TUN_TEST'] == '1';
  testWidgets(
    'Windows TUN changes IPv4 egress and restores the initial route',
    (tester) async {
      await verifyWindowsNetworkPrivileges();
      final baseRoute = await _physicalRouteIndex();
      final fixture = File('secrets/subscription-url.txt');
      if (!await fixture.exists()) {
        throw StateError('The private subscription fixture is missing.');
      }
      final profile = await _loadProfile(fixture);
      final baseline = await _publicIPv4();
      final policy = const RoutingPolicy().withDefaultExit(
        ExitKind.vless,
        profileId: profile.id,
      );
      final configuration = compileXrayConfig(policy, [profile]);
      final temp = await Directory.systemTemp.createTemp('uni-vpn-tun-smoke-');
      final backend = WindowsXrayBackend(supportDirectory: () async => temp);
      try {
        expect(
          await _physicalRouteIndex() == baseRoute,
          isTrue,
          reason: 'The baseline route must stay selected until the TUN starts.',
        );
        try {
          await backend.connect(configuration);
          expect(
            await _publicIPv4() != baseline,
            isTrue,
            reason: 'System HTTPS must leave through the VPS IPv4 while TUN is active.',
          );
        } finally {
          await backend.disconnect();
          expect(
            await _physicalRouteIndex() == baseRoute,
            isTrue,
            reason: 'Disconnect must restore the original physical route.',
          );
        }
        expect(
          await _publicIPv4() == baseline,
          isTrue,
          reason: 'Disconnect must restore the original public IPv4.',
        );
      } finally {
        await temp.delete(recursive: true);
      }
    },
    skip: !Platform.isWindows || !enabled,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
