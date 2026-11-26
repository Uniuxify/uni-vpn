import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/xray_installer.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/profile.dart';
import 'package:uni_vpn_client/domain/route_inspector.dart';
import 'package:uni_vpn_client/domain/routing_profiles.dart';
import 'package:uni_vpn_client/domain/standard_routing.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';
import 'package:uni_vpn_client/domain/zapret_plan.dart';

final _proxy = parseVlessUri(
  'vless://123e4567-e89b-12d3-a456-426614174000@vpn.example.com:443'
  '?security=reality&sni=front.example.com&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=abcd#Proxy',
);

void main() {
  test(
    'Standard compiles each source alternative and routes Other to VLESS',
    () {
      final policy = standardRoutingPolicy(proxyId: _proxy.id);
      final config = compileXrayConfig(policy, [_proxy]);
      final routing = config['routing'] as Map<String, Object?>;
      final rules = routing['rules'] as List<Map<String, Object?>>;
      expect(
        rules.map((rule) {
          if (rule['ruleTag'] == 'default') {
            return 'other=${rule['outboundTag']}';
          }
          final entry = rule.entries.singleWhere(
            (entry) => const {
              'domain',
              'ip',
              'protocol',
              'process',
            }.contains(entry.key),
          );
          final values = entry.value as List<String>;
          return '${entry.key}:${values.join(',')}=${rule['outboundTag']}';
        }),
        [
          'protocol:bittorrent=direct',
          'domain:domain:youtube.com,domain:youtu.be,domain:youtube-nocookie.com,domain:googlevideo.com,domain:ytimg.com=direct',
          'domain:domain:discord.com,domain:discord.gg,domain:discord.media,domain:discordapp.com,domain:discordapp.net,domain:discordcdn.com=direct',
          'domain:geosite:category-ads-all=block',
          'domain:geosite:twitch,geosite:deepseek=direct',
          'ip:91.149.221.214=direct',
          'process:Battle.net.exe,Hearthstone.exe=direct',
          'ip:geoip:private=direct',
          'domain:geosite:private=direct',
          'domain:geosite:category-ru=direct',
          'ip:geoip:ru=direct',
          'other=vless:${_proxy.id}',
        ],
      );
      expect(
        ZapretPlan.fromPolicy(policy)!.domains,
        containsAll(['googlevideo.com', 'discord.media']),
      );
      expect(
        inspectRoute(policy, domain: 'youtube.com').winner?.name,
        'YouTube',
      );
      expect(
        inspectRoute(policy, domain: 'youtube.com').uncertain.single.name,
        'BitTorrent',
      );
    },
  );

  test(
    'Fresh Standard requires a proxy while legacy routing stays selected',
    () {
      final fresh = withStandardRouting();
      expect(fresh.activeId, standardRoutingId);
      expect(fresh.active.policy.defaultExit, ExitKind.vless);
      expect(
        () => compileXrayConfig(fresh.active.policy, [_proxy]),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Other'),
          ),
        ),
      );
      final legacy = const RoutingPolicy(defaultExit: ExitKind.block);
      final migrated = withStandardRouting(legacy: legacy, proxyId: _proxy.id);
      expect(migrated.activeId, legacyRoutingProfileId);
      expect(migrated.active.policy.defaultExit, ExitKind.block);
      expect(
        migrated.select(standardRoutingId).active.policy.defaultProfileId,
        _proxy.id,
      );
      expect(withStandardRouting(existing: migrated), same(migrated));
    },
  );

  final executable = File('runtime/xray/$xrayVersion/xray.exe').absolute;
  test(
    'Pinned Windows Xray validates Standard with its bundled geodata',
    () async {
      final root = await Directory.systemTemp.createTemp('uni-vpn-standard-');
      addTearDown(() => root.delete(recursive: true));
      final config = File('${root.path}/config.json');
      await config.writeAsString(
        jsonEncode(
          compileXrayConfig(standardRoutingPolicy(proxyId: _proxy.id), [
            _proxy,
          ]),
        ),
      );
      final result = await Process.run(
        executable.path,
        ['run', '-test', '-c', config.path],
        workingDirectory: executable.parent.path,
        environment: {'XRAY_LOCATION_ASSET': executable.parent.path},
      );
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    },
    skip: !Platform.isWindows || !executable.existsSync(),
  );
}
