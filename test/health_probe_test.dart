import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/health_probe.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/profile.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

void main() {
  test('health probe is local and always routes through VLESS', () {
    const profile = VlessProfile(
      id: 'p1',
      name: 'Example',
      address: 'vpn.example.com',
      port: 443,
      userId: '123e4567-e89b-12d3-a456-426614174000',
      serverName: 'www.example.com',
      publicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      shortId: 'abcd',
      fingerprint: 'chrome',
      flow: '',
      spiderX: '/',
    );
    final path = createPath(
      name: 'Proxy',
      conditions: [const Condition(ConditionKind.domain, 'example.com')],
      exit: ExitKind.vless,
      profileId: profile.id,
      priority: 10,
    );
    final config = addHealthProbe(
      compileXrayConfig(RoutingPolicy(paths: [path]), [profile]),
      port: 18765,
    );
    final inbound = (config['inbounds'] as List<Map<String, Object?>>).last;
    final rules =
        (config['routing'] as Map<String, Object?>)['rules']
            as List<Map<String, Object?>>;
    expect(inbound['listen'], '127.0.0.1');
    expect(inbound['port'], 18765);
    expect(rules.first['inboundTag'], ['health-http']);
    expect(rules.first['outboundTag'], 'vless:p1');
  });

  test('health probe rejects a policy with no active VLESS exit', () {
    final config = compileXrayConfig(const RoutingPolicy(), []);
    expect(() => addHealthProbe(config, port: 18765), throwsFormatException);
  });
}
