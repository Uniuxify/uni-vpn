import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/health_probe.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/profile.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

void main() {
  final executable = File('runtime/xray/v26.10.31/xray.exe');
  test(
    'pinned Xray accepts generated VLESS, TUN, and geodata configuration',
    () async {
      final profile = VlessProfile(
        id: 'test-profile',
        name: 'Example',
        address: 'vpn.example.com',
        port: 443,
        userId: '123e4567-e89b-12d3-a456-426614174000',
        serverName: 'www.example.com',
        publicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        shortId: 'abcd',
        fingerprint: 'chrome',
        flow: 'xtls-rprx-vision',
        spiderX: '/',
      );
      final policy = RoutingPolicy(
        paths: [
          createPath(
            name: 'Ads',
            conditions: [
              const Condition(ConditionKind.geosite, 'category-ads-all'),
            ],
            exit: ExitKind.block,
            priority: 10,
          ),
          createPath(
            name: 'RU',
            conditions: [
              const Condition(ConditionKind.geosite, 'category-ru'),
              const Condition(ConditionKind.geoip, 'ru'),
            ],
            exit: ExitKind.direct,
            priority: 20,
          ),
          createPath(
            name: 'Proxy',
            conditions: [const Condition(ConditionKind.domain, 'chatgpt.com')],
            exit: ExitKind.vless,
            profileId: profile.id,
            priority: 30,
          ),
        ],
      );
      final directory = await Directory.systemTemp.createTemp(
        'uni-vpn-xray-test-',
      );
      final configFile = File(
        '${directory.path}${Platform.pathSeparator}config.json',
      );
      try {
        await configFile.writeAsString(
          jsonEncode(
            addHealthProbe(compileXrayConfig(policy, [profile]), port: 18765),
          ),
        );
        final result = await Process.run(
          executable.absolute.path,
          ['run', '-test', '-c', configFile.path],
          environment: {'XRAY_LOCATION_ASSET': executable.absolute.parent.path},
        );
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
      } finally {
        if (await configFile.exists()) await configFile.delete();
        await directory.delete();
      }
    },
    skip: !executable.existsSync(),
  );
}
