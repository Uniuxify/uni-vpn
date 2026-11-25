import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/subscription_client.dart';
import 'package:uni_vpn_client/domain/health_probe.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

Future<InternetAddress> _publicIp({
  required int proxyPort,
  required String host,
}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
  try {
    final request = await client
        .getUrl(Uri.https(host))
        .timeout(const Duration(seconds: 12));
    final response = await request.close().timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw StateError('IP probe returned an error.');
    }
    final value = await utf8.decoder
        .bind(response)
        .join()
        .timeout(const Duration(seconds: 12));
    final address = InternetAddress.tryParse(value.trim());
    if (address == null) {
      throw StateError('IP probe returned an invalid address.');
    }
    return address;
  } finally {
    client.close(force: true);
  }
}

Future<int> _availablePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

Future<void> _waitForProxy(int port) async {
  for (var attempt = 0; attempt < 40; attempt++) {
    try {
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 300),
      );
      socket.destroy();
      return;
    } on SocketException {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
  throw StateError('Xray local test proxy did not open.');
}

void main() {
  final fixture = File('secrets/subscription-url.txt');
  final executable = File('runtime/xray/v26.10.31/xray.exe');
  final enabled = Platform.environment['UNI_VPN_LIVE_TEST'] == '1';
  final testIPv6 = Platform.environment['UNI_VPN_LIVE_PROXY_IPV6_TEST'] == '1';
  test(
    'private VLESS profile reaches HTTPS through the VPS',
    () async {
      final subscription = SubscriptionClient();
      Directory? directory;
      Process? process;
      var stage = 'startup';
      try {
        final profiles = await subscription.fetch(
          (await fixture.readAsString()).trim(),
        );
        if (profiles.isEmpty) {
          throw StateError('Subscription has no VLESS profile.');
        }
        final profile = profiles.first;
        final port = await _availablePort();
        final policy = const RoutingPolicy().withDefaultExit(
          ExitKind.vless,
          profileId: profile.id,
        );
        final config = addHealthProbe(
          compileXrayConfig(policy, [profile]),
          port: port,
        );
        config['inbounds'] = [
          (config['inbounds'] as List<Map<String, Object?>>).last,
        ];
        final rules =
            (config['routing'] as Map<String, Object?>)['rules']
                as List<Map<String, Object?>>;
        if (rules.first['outboundTag'] != 'vless:${profile.id}') {
          throw StateError('The local test proxy is not routed through VLESS.');
        }
        directory = await Directory.systemTemp.createTemp(
          'uni-vpn-live-proxy-',
        );
        final file = File(
          '${directory.path}${Platform.pathSeparator}config.json',
        );
        await file.writeAsString(jsonEncode(config), flush: true);
        process = await Process.start(
          executable.absolute.path,
          ['run', '-c', file.path],
          environment: {'XRAY_LOCATION_ASSET': executable.absolute.parent.path},
        );
        process.stdout.drain<void>();
        process.stderr.drain<void>();
        await _waitForProxy(port);
        stage = 'IPv4 HTTPS';
        await _publicIp(proxyPort: port, host: 'api.ipify.org');
        if (testIPv6) {
          stage = 'IPv6 HTTPS';
          final address = await _publicIp(
            proxyPort: port,
            host: 'api6.ipify.org',
          );
          if (address.type != InternetAddressType.IPv6) {
            throw StateError(
              'The IPv6 endpoint did not report an IPv6 address.',
            );
          }
        }
      } catch (error) {
        fail(
          'Live VLESS connectivity check failed at $stage (${error.runtimeType}).',
        );
      } finally {
        process?.kill();
        if (process != null) {
          await process.exitCode.timeout(
            const Duration(seconds: 3),
            onTimeout: () => -1,
          );
        }
        if (directory != null) {
          final file = File(
            '${directory.path}${Platform.pathSeparator}config.json',
          );
          if (await file.exists()) await file.delete();
          await directory.delete();
        }
        subscription.close();
      }
    },
    skip: !enabled || !fixture.existsSync() || !executable.existsSync(),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
