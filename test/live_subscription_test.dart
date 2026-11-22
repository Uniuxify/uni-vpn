import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/subscription_client.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

void main() {
  final fixture = File('secrets/subscription-url.txt');
  final enabled = Platform.environment['UNI_VPN_LIVE_TEST'] == '1';
  test(
    'private subscription provides a usable VLESS + REALITY profile',
    () async {
      final url = (await fixture.readAsString()).trim();
      final client = SubscriptionClient();
      try {
        final profiles = await client.fetch(url);
        expect(profiles, isNotEmpty);
        final path = createPath(
          name: 'Proxy probe',
          conditions: [const Condition(ConditionKind.domain, 'example.com')],
          exit: ExitKind.vless,
          profileId: profiles.first.id,
          priority: 10,
        );
        final config = compileXrayConfig(
          RoutingPolicy(paths: [path]),
          profiles,
        );
        expect(config['outbounds'], isNotEmpty);
        final executable = File('runtime/xray/v26.10.31/xray.exe');
        if (await executable.exists()) {
          final directory = await Directory.systemTemp.createTemp(
            'uni-vpn-live-',
          );
          final file = File(
            '${directory.path}${Platform.pathSeparator}config.json',
          );
          try {
            await file.writeAsString(jsonEncode(config), flush: true);
            final result = await Process.run(
              executable.absolute.path,
              ['run', '-test', '-c', file.path],
              environment: {
                'XRAY_LOCATION_ASSET': executable.absolute.parent.path,
              },
            );
            expect(
              result.exitCode,
              0,
              reason: 'Xray rejected the imported profile configuration.',
            );
          } finally {
            if (await file.exists()) await file.delete();
            await directory.delete();
          }
        }
      } finally {
        client.close();
      }
    },
    skip: !enabled || !fixture.existsSync(),
  );
}
