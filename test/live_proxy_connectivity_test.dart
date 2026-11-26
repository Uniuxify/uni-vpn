import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/connection_health_io.dart';
import 'package:uni_vpn_client/application/private_config_directory.dart';
import 'package:uni_vpn_client/application/subscription_client.dart';
import 'package:uni_vpn_client/domain/health_probe.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

const _cloudflareHost = 'cloudflare-dns.com';
const _cloudflareIPv4 = '1.1.1.1';
const _cloudflareIPv6 = '[2606:4700:4700::1111]';

Future<ProcessResult> _cloudflareDns(int proxyPort, String destination) =>
    Process.run('curl.exe', [
      '--disable',
      '--silent',
      '--show-error',
      '--fail',
      '--max-time',
      '12',
      '--proxy',
      'http://127.0.0.1:$proxyPort',
      '--noproxy',
      '',
      '--connect-to',
      '$_cloudflareHost:443:$destination:443',
      '--header',
      'accept: application/dns-json',
      'https://$_cloudflareHost/dns-query?name=example.com&type=A',
    ]);

Future<String?> _cloudflareOutcome(int proxyPort, String destination) async {
  try {
    final result = await _cloudflareDns(proxyPort, destination);
    if (result.exitCode != 0) return 'curl exit ${result.exitCode}';
    final response = jsonDecode(result.stdout as String);
    if (response case {'Status': 0, 'Answer': final List<dynamic> answers}) {
      if (answers.isNotEmpty) return null;
    }
    return 'no successful DNS answer';
  } catch (error) {
    return error.runtimeType.toString();
  }
}

Future<void> _compareIpv6Egress(int proxyPort) async {
  String? ipifyFailure;
  try {
    final address = await _publicIp(
      proxyPort: proxyPort,
      host: 'api6.ipify.org',
    );
    if (address.type != InternetAddressType.IPv6) {
      ipifyFailure = 'response was not IPv6';
    }
  } catch (error) {
    ipifyFailure = error.runtimeType.toString();
  }
  final results = {
    'ipify IPv6 hostname': ipifyFailure,
    'Cloudflare IPv4 literal': await _cloudflareOutcome(
      proxyPort,
      _cloudflareIPv4,
    ),
    'Cloudflare IPv6 literal': await _cloudflareOutcome(
      proxyPort,
      _cloudflareIPv6,
    ),
  };
  for (final entry in results.entries) {
    debugPrint('${entry.key}: ${entry.value ?? 'passed'}');
  }
  if (results.values.any((value) => value != null)) {
    throw StateError('One or more egress comparison probes failed.');
  }
}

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
  test('IPv6 HTTPS probe requests a literal CONNECT destination', () async {
    final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(proxy.close);
    final request = proxy.first.then((connection) async {
      try {
        return await utf8.decoder
            .bind(connection)
            .transform(const LineSplitter())
            .first;
      } finally {
        connection.destroy();
      }
    });
    final curl = _cloudflareDns(proxy.port, _cloudflareIPv6);
    expect(
      await request.timeout(const Duration(seconds: 5)),
      'CONNECT $_cloudflareIPv6:443 HTTP/1.1',
    );
    await curl;
  }, skip: !Platform.isWindows);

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
        final file = await PrivateConfigDirectory(directory).prepare();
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
        stage = 'VLESS health check';
        await checkConnectionHealth(port, useVless: true);
        if (testIPv6) {
          stage = 'IPv6 egress comparison';
          await _compareIpv6Egress(port);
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
        if (directory != null) await directory.delete(recursive: true);
        subscription.close();
      }
    },
    skip:
        !Platform.isWindows ||
        !enabled ||
        !fixture.existsSync() ||
        !executable.existsSync(),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
