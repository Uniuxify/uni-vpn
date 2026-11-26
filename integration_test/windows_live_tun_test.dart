import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart'
    show
        DropdownButtonFormField,
        Key,
        ListView,
        NavigationBar,
        Scrollable,
        SizedBox,
        TextField;
import 'package:uni_vpn_client/application/app_controller.dart';
import 'package:uni_vpn_client/application/backend_io.dart';
import 'package:uni_vpn_client/application/geodata_loader_io.dart';
import 'package:uni_vpn_client/application/repository.dart';
import 'package:uni_vpn_client/application/repository_io.dart';
import 'package:uni_vpn_client/application/rule_data_validator_io.dart';
import 'package:uni_vpn_client/application/subscription_client.dart';
import 'package:uni_vpn_client/application/tun_readiness_io.dart';
import 'package:uni_vpn_client/application/windows_privileges.dart';
import 'package:uni_vpn_client/application/xray_executable_io.dart';
import 'package:uni_vpn_client/application/xray_installer.dart';
import 'package:uni_vpn_client/application/xray_installer_io.dart';
import 'package:uni_vpn_client/application/zapret_manager_io.dart';
import 'package:uni_vpn_client/application/zapret_strategy_test.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/profile.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';
import 'package:uni_vpn_client/domain/zapret_plan.dart';
import 'package:uni_vpn_client/ui/app.dart';

import '../test/support/stun_probe.dart';

const _directHost = 'api.ipify.org';
const _proxyHost = 'api64.ipify.org';
const _ipv6Host = 'api6.ipify.org';
const _dnsResolvers = ['1.1.1.1', '8.8.8.8'];
const _blockedHost = 'example.com';
const _addressOnlyHost = 'www.iana.org';
const _plainDirectHost = 'example.org';
const _zapretVersion = '1.10.4';
const _zapretMarker =
    '1.10.4 291af673bd0238506f9548e0e94ca0abf244000f4c9a06960544fb01c5f97b34';
const _rollbackVersion = '1.10.3';
const _rollbackMarker =
    '1.10.3 244314ae1c24538a0d751601da8e0c925c843371eec4456eb15f14c4fd6b7058';

// Use the Windows version file without touching the user's credential store.
class _RollbackRepository extends MemoryRepository {
  _RollbackRepository(Directory support)
    : _windows = WindowsRepository(supportDirectory: () async => support);

  final WindowsRepository _windows;

  @override
  Future<String?> loadZapretVersion() => _windows.loadZapretVersion();

  @override
  Future<void> saveZapretVersion(String version) =>
      _windows.saveZapretVersion(version);
}

Future<String> _ipv6ProbeRoute([InternetAddress? address]) async {
  final result = await Process.run('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-WindowStyle',
    'Hidden',
    '-Command',
    '''
\$best = Find-NetRoute -RemoteIPAddress '${address?.address ?? '2606:4700:4700::1111'}' -ErrorAction SilentlyContinue | Where-Object DestinationPrefix | Select-Object -First 1
if (\$best) { \$best.InterfaceAlias } else { 'no route' }
''',
  ]);
  final route = result.stdout.toString().trim();
  if (result.exitCode != 0 || route.isEmpty) {
    throw StateError('Could not check the selected Windows IPv6 route.');
  }
  return route;
}

Future<Map<String, bool>> _checkDns(String phase) async {
  final outcomes = <String, bool>{};
  for (final resolver in _dnsResolvers) {
    for (final tcp in [false, true]) {
      final result = await Process.run('nslookup.exe', [
        if (tcp) '-vc' else '-novc',
        '-type=A',
        '-timeout=3',
        '-retry=1',
        'example.com.',
        resolver,
      ]);
      final output = result.stdout.toString();
      final name = RegExp(
        r'^.*\bexample\.com\.?[ \t\r]*$',
        multiLine: true,
      ).firstMatch(output);
      final answered =
          result.exitCode == 0 &&
          name != null &&
          RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}\b')
              .allMatches(output.substring(name.end))
              .any(
                (match) =>
                    InternetAddress.tryParse(match[0]!)?.type ==
                    InternetAddressType.IPv4,
              );
      final transport = tcp ? 'TCP' : 'UDP';
      outcomes['$resolver $transport'] = answered;
      debugPrint(
        'DNS $transport $resolver ($phase): ${answered ? 'passed' : 'failed'}.',
      );
    }
  }
  return outcomes;
}

Future<int> _zapretProcessCount() async {
  final result = await Process.run('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-WindowStyle',
    'Hidden',
    '-Command',
    r"@(Get-Process -Name winws,winws2 -ErrorAction SilentlyContinue).Count",
  ]);
  final count = int.tryParse(result.stdout.toString().trim());
  if (result.exitCode != 0 || count == null) {
    throw StateError('Could not verify the Windows Zapret process state.');
  }
  return count;
}

Future<void> _copyVerifiedXrayFixture(Directory support) async {
  final fixture = WindowsXrayInstaller(
    supportDirectory: () async => Directory('runtime').absolute,
  );
  final executable = await fixture.verifiedExecutable();
  if (executable == null) {
    throw StateError(
      'Install the pinned Xray fixture with scripts/install-xray.ps1.',
    );
  }
  final target = await Directory('${support.path}/xray/$xrayVersion')
      .create(recursive: true);
  for (final name in [
    'xray.exe',
    'wintun.dll',
    'geoip.dat',
    'geosite.dat',
    '.verified-release',
  ]) {
    await File('${executable.parent.path}/$name').copy('${target.path}/$name');
  }
}

Future<bool> _runsInstalledXray(Directory support) async {
  final process = await Process.run('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-WindowStyle',
    'Hidden',
    '-Command',
    'Get-CimInstance Win32_Process -Filter "ParentProcessId = $pid AND Name = \'xray.exe\'" '
        '| Select-Object -ExpandProperty ExecutablePath',
  ]);
  final expected = File('${support.path}/xray/$xrayVersion/xray.exe').uri
      .toFilePath(windows: true);
  return process.exitCode == 0 &&
      process.stdout.toString().trim().toLowerCase() == expected.toLowerCase();
}

Future<void> _copyVerifiedZapretFixture(
  Directory support, {
  String version = _zapretVersion,
  String fixtureRoot = 'runtime/zapret',
  String expectedMarker = _zapretMarker,
}) async {
  final source = Directory('$fixtureRoot/$version').absolute;
  final marker = File('${source.path}/.verified-release');
  if (!await marker.exists() ||
      (await marker.readAsString()).trim() != expectedMarker) {
    throw StateError(
      'Install the verified Zapret fixture $version under $fixtureRoot first.',
    );
  }
  final output = Directory('${support.path}/zapret/$version');
  await output.create(recursive: true);
  await for (final entry in source.list(recursive: true, followLinks: false)) {
    if (entry is Link) {
      throw StateError('The verified Zapret fixture contains a link.');
    }
    if (entry is! File) continue;
    final copy = File(
      '${output.path}/${entry.path.substring(source.path.length + 1)}',
    );
    await copy.parent.create(recursive: true);
    await entry.copy(copy.path);
  }
}

Future<bool> _runsRollbackExecutable(Directory support) async {
  final result = await Process.run('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-WindowStyle',
    'Hidden',
    '-Command',
    r'Get-Process -Name winws -ErrorAction Stop | Select-Object -ExpandProperty Path',
  ]);
  final expected = File(
    '${support.path}/zapret/$_rollbackVersion/'
    'zapret-discord-youtube-$_rollbackVersion/bin/winws.exe',
  ).uri.toFilePath(windows: true);
  return result.exitCode == 0 &&
      result.stdout.toString().trim().toLowerCase() == expected.toLowerCase();
}

// Use a separate process to exercise system routing without a proxy API.
Future<ProcessResult> _request(
  String host, {
  InternetAddress? address,
}) => Process.run('curl.exe', [
  '--disable',
  if (address?.type == InternetAddressType.IPv6) '--ipv6' else '--ipv4',
  '--noproxy',
  '*',
  '--fail',
  '--silent',
  '--max-time',
  '12',
  if (address != null) ...[
    '--resolve',
    '$host:443:${address.type == InternetAddressType.IPv6 ? '[${address.address}]' : address.address}',
  ],
  'https://$host/',
]);

Future<String> _publicIPv4(String host) async {
  final response = await _request(host);
  final address = _readPublicIPv4(response);
  if (address != null) return address;
  throw StateError(
    'Could not obtain the public IPv4 from $host (curl exit ${response.exitCode}).',
  );
}

Future<void> _verifyTrafficLog(
  WidgetTester tester,
  AppController controller,
  InternetAddress blockedAddress, {
  required bool zapretProxy,
}) async {
  Future<void> openTab(String label) async {
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(label),
      ),
    );
    await tester.pumpAndSettle();
  }

  await openTab('Settings');
  try {
    final button = find.text('View live logs');
    await tester.scrollUntilVisible(
      button,
      250,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await Scrollable.ensureVisible(tester.element(button), alignment: 0.4);
    await tester.pumpAndSettle();
    await tester.tap(button.hitTestable());
    await tester.pumpAndSettle();
    try {
      final log = controller.trafficLog!;
      final timestamp = find.textContaining(
        RegExp(r'^\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}\]$'),
      );
      final observed = <String>{};
      for (final (host, route) in [
        (_plainDirectHost, 'Direct'),
        (_directHost, 'Zapret → Direct'),
        (_proxyHost, zapretProxy ? 'Zapret → Proxy' : 'Proxy'),
        (_blockedHost, 'Block'),
      ]) {
        final address = host == _blockedHost
            ? blockedAddress
            : (await InternetAddress.lookup(
                host,
                type: InternetAddressType.IPv4,
              )).first;
        final previousEntries = log.entries.toSet();
        final result = await _request(host, address: address);
        expect(
          result.exitCode,
          route == 'Block' ? anyOf(7, 28, 35, 52, 56) : 0,
        );
        bool showsDecision() => log.entries.any(
          (entry) =>
              !previousEntries.contains(entry) &&
              entry.route == route &&
              (entry.destination == 'tcp:${address.address}:443' ||
                  entry.destination == 'tcp:$host:443'),
        );
        final deadline = DateTime.now().add(const Duration(seconds: 3));
        while (!showsDecision() && DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(
          showsDecision(),
          isTrue,
          reason: 'The live log must show $host as $route.',
        );
        observed.add(route);
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(timestamp, findsNothing);
      await tester.tap(find.text('Show time'));
      await tester.pumpAndSettle();
      expect(timestamp, findsWidgets);
      debugPrint('Windows TUN live log observed ${observed.join(', ')}.');
    } finally {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    expect(controller.trafficLog!.entries, isEmpty);
  } finally {
    await openTab('Home');
  }
}

String? _readPublicIPv4(ProcessResult response) {
  final value = response.stdout.toString().trim();
  if (response.exitCode != 0 ||
      InternetAddress.tryParse(value)?.type != InternetAddressType.IPv4) {
    return null;
  }
  return value;
}

Future<InternetAddress?> _publicIPv6(
  InternetAddress destination,
  String phase,
) async {
  final response = await _request(_ipv6Host, address: destination);
  final address = InternetAddress.tryParse(response.stdout.toString().trim());
  final valid =
      response.exitCode == 0 && address?.type == InternetAddressType.IPv6;
  debugPrint(
    'IPv6 HTTPS ($phase): ${valid ? 'passed' : 'failed'} (curl exit ${response.exitCode}).',
  );
  return valid ? address : null;
}

Future<InternetAddress> _resolveIPv6Destination() async {
  // Ask DNS for AAAA records even when Windows has no usable IPv6 uplink yet.
  final result = await Process.run('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-WindowStyle',
    'Hidden',
    '-Command',
    "Resolve-DnsName -Name '$_ipv6Host' -Type AAAA -DnsOnly -ErrorAction Stop | Where-Object Type -eq 'AAAA' | Select-Object -ExpandProperty IPAddress -First 1",
  ]);
  final address = InternetAddress.tryParse(result.stdout.toString().trim());
  if (result.exitCode != 0 || address?.type != InternetAddressType.IPv6) {
    throw StateError('The IPv6 HTTPS endpoint returned no usable AAAA record.');
  }
  return address!;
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

Future<bool> _checkStunPhase(
  InternetAddress server,
  String baseline,
  String phase,
  int physicalIndex, {
  bool expectTun = true,
}) async {
  final route = await Process.run('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-WindowStyle',
    'Hidden',
    '-Command',
    '''
\$ErrorActionPreference = 'Stop'
\$best = Find-NetRoute -RemoteIPAddress '${server.address}' | Where-Object DestinationPrefix | Select-Object -First 1
if (-not \$best) { exit 1 }
if (\$best.InterfaceAlias -eq 'uni-vpn') { 'tun' }
elseif (\$best.InterfaceIndex -eq $physicalIndex) { 'physical' }
else { 'other' }
''',
  ]);
  final adapter = route.exitCode == 0
      ? route.stdout.toString().trim()
      : 'unknown';
  String? mapped;
  try {
    mapped = await probeStunIPv4(server);
  } on StateError {
    // A failed probe must still record the route and allow the other phases.
  }
  final result = mapped == null
      ? 'no valid reply'
      : mapped == baseline
      ? 'baseline IPv4'
      : 'different IPv4';
  debugPrint('VLESS UDP STUN ($phase): Windows route=$adapter, $result');
  return expectTun
      ? adapter == 'tun' && mapped != null && mapped != baseline
      : adapter == 'physical' && mapped == baseline;
}

Future<bool> _checkZapretPhase(
  ZapretProbe probe,
  String strategy,
  String phase,
  String directBaseline,
  String proxyBaseline, {
  bool requireYouTube = false,
}) async {
  final scoped = await _request(_directHost);
  final unrelated = await _request(_plainDirectHost);
  final sameIPv4 = _readPublicIPv4(scoped) == directBaseline;
  debugPrint(
    'Direct controls ($strategy, $phase): scoped IPv4 unchanged=$sameIPv4 '
    '(curl exit ${scoped.exitCode}), unrelated curl exit ${unrelated.exitCode}',
  );
  final proxy = await _request(_proxyHost);
  final proxyAddress = _readPublicIPv4(proxy);
  final differentProxyIPv4 =
      proxyAddress != null && proxyAddress != proxyBaseline;
  debugPrint(
    'VLESS HTTPS ($strategy, $phase): IPv4 changed=$differentProxyIPv4 '
    '(curl exit ${proxy.exitCode})',
  );
  final elapsed = await probe.check(ZapretTarget.youtube);
  debugPrint(
    'YouTube HTTPS ($strategy): $phase=${elapsed == null ? 'failed' : 'passed'}',
  );
  return sameIPv4 &&
      unrelated.exitCode == 0 &&
      differentProxyIPv4 &&
      (!requireYouTube || elapsed != null);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final enabled = Platform.environment['UNI_VPN_LIVE_TUN_TEST'] == '1';
  final crashMarker = Platform.environment['UNI_VPN_LIVE_CRASH_MARKER'];
  final testIPv6 = Platform.environment['UNI_VPN_LIVE_IPV6_EGRESS_TEST'] == '1';
  final testDns = Platform.environment['UNI_VPN_LIVE_DNS_TEST'] == '1';
  final withZapret = Platform.environment['UNI_VPN_LIVE_ZAPRET_TEST'] == '1';
  final appOrder =
      withZapret &&
      Platform.environment['UNI_VPN_LIVE_ZAPRET_APP_CONNECT'] == '1';
  final testSettingsStrategy =
      appOrder &&
      Platform.environment['UNI_VPN_LIVE_ZAPRET_SETTINGS_TEST'] == '1';
  final testRollback =
      appOrder &&
      Platform.environment['UNI_VPN_LIVE_ZAPRET_ROLLBACK_TEST'] == '1';
  final testReferenceGraph =
      appOrder &&
      Platform.environment['UNI_VPN_LIVE_REFERENCE_GRAPH_TEST'] == '1';
  final testCancelConnect =
      appOrder &&
      Platform.environment['UNI_VPN_LIVE_CANCEL_CONNECT_TEST'] == '1';
  final testZapretProxyExit =
      appOrder &&
      Platform.environment['UNI_VPN_LIVE_ZAPRET_PROXY_EXIT_TEST'] == '1';
  final testTrafficLog =
      appOrder && Platform.environment['UNI_VPN_LIVE_TRAFFIC_LOG_TEST'] == '1';
  final testStunProcess =
      Platform.environment['UNI_VPN_LIVE_UDP_PROCESS_TEST'] == '1';
  final physicalCapture =
      Platform.environment['UNI_VPN_LIVE_ZAPRET_PHYSICAL_INTERFACE'] == '1';
  final strategy =
      Platform.environment['UNI_VPN_LIVE_ZAPRET_STRATEGY'] ?? 'general.bat';
  testWidgets(
    'Windows TUN enforces Direct, VLESS, and Block together and restores the original route',
    (tester) async {
      await verifyWindowsNetworkPrivileges();
      final baseRoute = await findWindowsPhysicalInterface();
      final baseIPv6Route = await _ipv6ProbeRoute();
      final dnsBaseline = testDns ? await _checkDns('baseline') : null;
      Map<String, bool>? connectedDns;
      debugPrint('IPv6 baseline route present: ${baseIPv6Route != 'no route'}');
      if (withZapret && await _zapretProcessCount() != 0) {
        throw StateError(
          'Stop the other Zapret process before running the coexistence test.',
        );
      }
      final fixture = File('secrets/subscription-url.txt');
      if (!await fixture.exists()) {
        throw StateError('The private subscription fixture is missing.');
      }
      final directBaseline = await _publicIPv4(_directHost);
      final proxyBaseline = await _publicIPv4(_proxyHost);
      final ipv6Destination = testIPv6 ? await _resolveIPv6Destination() : null;
      final ipv6EgressBaseline = ipv6Destination == null
          ? null
          : await _publicIPv6(ipv6Destination, 'baseline');
      InternetAddress? connectedIPv6;
      final stunServer = (await InternetAddress.lookup(
        'stun.cloudflare.com',
        type: InternetAddressType.IPv4,
      )).first;
      final stunBaseline = await probeStunIPv4(stunServer);
      final blockedAddress = (await InternetAddress.lookup(
        _blockedHost,
        type: InternetAddressType.IPv4,
      )).first;
      expect(
        (await _request(_blockedHost, address: blockedAddress)).exitCode,
        0,
        reason: 'The block probe must be reachable before starting TUN.',
      );
      final addressOnly = appOrder
          ? (await InternetAddress.lookup(
              _addressOnlyHost,
              type: InternetAddressType.IPv4,
            )).first
          : null;
      if (addressOnly != null) {
        expect(
          addressOnly != blockedAddress,
          isTrue,
          reason: 'The domain and address probes must use different IPs.',
        );
        expect(
          (await _request(_addressOnlyHost, address: addressOnly)).exitCode,
          0,
          reason:
              'The address-only probe must be reachable before starting TUN.',
        );
      }
      RoutingPolicy policyFor(VlessProfile profile) => RoutingPolicy(
        paths: [
          if (testReferenceGraph) ...[
            createPath(
              name: 'Reference ads category block',
              conditions: const [
                Condition(ConditionKind.geosite, 'category-ads-all'),
              ],
              exit: ExitKind.block,
              priority: 60,
            ),
            createPath(
              name: 'Reference RU domain and IP direct',
              conditions: const [
                Condition(ConditionKind.geosite, 'category-ru'),
                Condition(ConditionKind.geoip, 'ru'),
              ],
              exit: ExitKind.direct,
              priority: 65,
            ),
            createPath(
              name: 'Reference Discord Zapret group',
              conditions: const [
                Condition(ConditionKind.serviceGroup, 'discord'),
              ],
              exit: ExitKind.direct,
              zapret: true,
              priority: 70,
            ),
          ],
          if (appOrder) ...[
            createPath(
              name: 'Earlier unrelated Direct control',
              conditions: const [
                Condition(ConditionKind.domainSuffix, _plainDirectHost),
              ],
              exit: ExitKind.direct,
              priority: 5,
            ),
            createPath(
              name: 'Shadowed Zapret path',
              conditions: const [
                Condition(ConditionKind.domainSuffix, _plainDirectHost),
              ],
              exit: ExitKind.direct,
              zapret: true,
              priority: 8,
            ),
            createPath(
              name: 'Direct for YouTube short links',
              conditions: const [
                Condition(ConditionKind.domainSuffix, 'youtu.be'),
              ],
              exit: ExitKind.direct,
              priority: 9,
            ),
          ],
          createPath(
            name: 'Direct HTTPS fixture',
            conditions: const [
              Condition(ConditionKind.domainSuffix, _directHost),
            ],
            exit: ExitKind.direct,
            zapret: withZapret,
            priority: 10,
          ),
          createPath(
            name: 'VLESS HTTPS fixture',
            conditions: const [Condition(ConditionKind.domain, _proxyHost)],
            exit: ExitKind.vless,
            profileId: profile.id,
            zapretNode: testZapretProxyExit
                ? ZapretNode(
                    id: 'live-zapret-proxy',
                    name: 'Outer REALITY',
                    exit: ExitKind.vless,
                    profileId: profile.id,
                  )
                : null,
            priority: 20,
          ),
          if (withZapret)
            createPath(
              name: 'YouTube HTTPS strategy check',
              conditions: [
                if (appOrder)
                  const Condition(ConditionKind.serviceGroup, 'youtube')
                else
                  const Condition(ConditionKind.domainSuffix, 'youtube.com'),
              ],
              exit: ExitKind.direct,
              zapret: true,
              priority: 15,
            ),
          createPath(
            name: 'VLESS STUN fixture',
            conditions: [
              if (testStunProcess)
                Condition(
                  ConditionKind.process,
                  File(Platform.resolvedExecutable).uri.pathSegments.last,
                )
              else
                Condition(ConditionKind.ip, stunServer.address),
            ],
            exit: ExitKind.vless,
            profileId: profile.id,
            priority: 25,
          ),
          if (ipv6Destination != null)
            createPath(
              name: 'VLESS IPv6 HTTPS fixture',
              conditions: [
                Condition(ConditionKind.ip, ipv6Destination.address),
              ],
              exit: ExitKind.vless,
              profileId: profile.id,
              priority: 26,
            ),
          if (!appOrder)
            createPath(
              name: 'Blocked HTTPS fixture',
              conditions: const [Condition(ConditionKind.domain, _blockedHost)],
              exit: ExitKind.block,
              priority: 30,
            ),
        ],
      );
      final temp = crashMarker == null
          ? await Directory.systemTemp.createTemp('uni-vpn-tun-smoke-')
          : await Directory('${File(crashMarker).parent.path}/support')
                .create();
      Future<Directory> supportDirectory() async => temp;
      Future<File> findExecutable() =>
          findXrayExecutable(supportDirectory: supportDirectory);
      final backend = WindowsXrayBackend(supportDirectory: supportDirectory);
      final zapret = WindowsZapretManager(
        supportDirectory: () async => temp,
        captureInterfaceIndex: physicalCapture && !appOrder ? baseRoute : null,
      );
      final controller = appOrder
          ? AppController(
              repository:
                  (testRollback
                        ? _RollbackRepository(temp)
                        : MemoryRepository())
                    ..zapretStrategy = strategy,
              backend: backend,
              zapretManager: zapret,
              xrayInstaller: WindowsXrayInstaller(
                supportDirectory: supportDirectory,
              ),
              ruleDataValidator: WindowsRuleDataValidator(
                findExecutable: findExecutable,
              ),
              geoDataLoader: WindowsGeoDataLoader(
                selectCore: () =>
                    selectXrayCore(supportDirectory: supportDirectory),
              ),
              verifyNetworkPrivileges: verifyWindowsNetworkPrivileges,
            )
          : null;
      try {
        await _copyVerifiedXrayFixture(temp);
        expect(
          Platform.environment['UNI_VPN_XRAY_PATH'],
          isNull,
          reason: 'Unset the developer override before testing installed Xray.',
        );
        if (withZapret) {
          await _copyVerifiedZapretFixture(temp);
          if (testRollback) {
            await _copyVerifiedZapretFixture(
              temp,
              version: _rollbackVersion,
              fixtureRoot: 'runtime/zapret-rollback',
              expectedMarker: _rollbackMarker,
            );
          }
          final version = testRollback ? _rollbackVersion : _zapretVersion;
          if (!(await zapret.strategies(version)).contains(strategy)) {
            throw StateError(
              'Choose a strategy from the verified Zapret fixture.',
            );
          }
        }
        expect(
          await findWindowsPhysicalInterface() == baseRoute,
          isTrue,
          reason: 'The baseline route must stay selected until the TUN starts.',
        );
        try {
          final RoutingPolicy policy;
          if (controller != null) {
            await controller.initialize();
            if (testSettingsStrategy) controller.zapretStrategies = [strategy];
            await tester.pumpWidget(UniVpnApp(controller: controller));
            expect(find.text('Disconnected'), findsOneWidget);
            await tester.tap(
              find.descendant(
                of: find.byType(NavigationBar),
                matching: find.text('Settings'),
              ),
            );
            await tester.pumpAndSettle();
            final input = find.widgetWithText(
              TextField,
              'HTTPS subscription URL',
            );
            final settingsList = find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first;
            if (testRollback) {
              expect(controller.zapretVersions, [
                _zapretVersion,
                _rollbackVersion,
              ]);
              expect(controller.zapretInstalled, _zapretVersion);
              final versionPicker = find.widgetWithText(
                DropdownButtonFormField<String>,
                'Zapret version',
              );
              await tester.scrollUntilVisible(
                versionPicker,
                250,
                scrollable: settingsList,
              );
              await tester.pumpAndSettle();
              await Scrollable.ensureVisible(
                tester.element(versionPicker),
                alignment: 0.4,
              );
              await tester.pumpAndSettle();
              await tester.tap(versionPicker.hitTestable());
              await tester.pumpAndSettle();
              await tester.tap(find.text(_rollbackVersion).last);
              await tester.pumpAndSettle();
              expect(controller.zapretInstalled, _rollbackVersion);
              final persisted = _RollbackRepository(temp);
              expect(await persisted.loadZapretVersion(), _rollbackVersion);
              await controller.initialize();
              expect(controller.zapretInstalled, _rollbackVersion);
              expect(controller.selectedZapretStrategy, strategy);
              debugPrint('Settings rollback and version reload passed.');
            }
            if (testSettingsStrategy) {
              final testStrategies = find.text('Test all strategies');
              await tester.scrollUntilVisible(
                testStrategies,
                250,
                scrollable: settingsList,
              );
              await tester.pumpAndSettle();
              await Scrollable.ensureVisible(
                tester.element(testStrategies),
                alignment: 0.4,
              );
              await tester.pumpAndSettle();
              expect(testStrategies.hitTestable(), findsOneWidget);
              await tester.tap(testStrategies);
              await tester.pump();
              for (
                var attempt = 0;
                controller.zapretBusy && attempt < 600;
                attempt++
              ) {
                await tester.pump(const Duration(milliseconds: 100));
              }
              expect(controller.zapretBusy, isFalse);
              final report = controller.zapretTestReport;
              expect(report, isNotNull);
              final result = report!.results.single;
              expect(result.strategy, strategy);
              expect(result.error, isNull);
              expect(result.checks.keys, unorderedEquals(ZapretTarget.values));
              expect(
                find.textContaining('Direct baseline: Discord'),
                findsOneWidget,
              );
              expect(find.textContaining('$strategy: Discord'), findsOneWidget);
              expect(await _zapretProcessCount(), 0);
              expect(await findWindowsPhysicalInterface(), baseRoute);
              debugPrint(
                'Settings strategy checks: ${result.successes}/${ZapretTarget.values.length} HTTPS targets passed.',
              );
            }
            if (testSettingsStrategy || testRollback) {
              await tester.scrollUntilVisible(
                input,
                -250,
                scrollable: settingsList,
              );
            }
            await tester.ensureVisible(input);
            await tester.enterText(
              input,
              (await fixture.readAsString()).trim(),
            );
            final import = find.text('Import subscription');
            await tester.ensureVisible(import);
            await tester.tap(import);
            await tester.pump();
            for (var attempt = 0; controller.busy && attempt < 200; attempt++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
            await tester.pump(const Duration(milliseconds: 300));
            expect(
              controller.profiles.isNotEmpty,
              isTrue,
              reason: 'Settings must import at least one VLESS profile.',
            );
            expect(
              find.textContaining(
                RegExp(r'^Imported \d+ subscription profiles\.$'),
              ),
              findsOneWidget,
            );
            debugPrint('Settings subscription import passed.');
            await controller.savePolicy(policyFor(controller.profiles.first));
            await tester.tap(
              find.descendant(
                of: find.byType(NavigationBar),
                matching: find.text('Routing'),
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(find.text('Add path'));
            await tester.pumpAndSettle();
            const blockName = 'HTTPS domain or IPv4 block';
            await tester.enterText(
              find.widgetWithText(TextField, 'Path name'),
              blockName,
            );
            final values = find.widgetWithText(TextField, 'Value');
            await tester.enterText(values.first, _blockedHost);
            final addCondition = find.text('Add condition');
            await tester.ensureVisible(addCondition);
            await tester.tap(addCondition);
            await tester.pumpAndSettle();
            expect(values, findsNWidgets(2));
            await tester.ensureVisible(values.last);
            await tester.enterText(values.last, addressOnly!.address);
            final exit = find.widgetWithText(
              DropdownButtonFormField<ExitKind>,
              'Exit',
            );
            await tester.ensureVisible(exit);
            await tester.tap(exit);
            await tester.pumpAndSettle();
            await tester.tap(find.text('Block').last);
            await tester.pumpAndSettle();
            final save = find.text('Save path');
            await tester.ensureVisible(save);
            await tester.tap(save);
            await tester.pumpAndSettle();
            policy = await controller.repository.loadPolicy();
            final path = analyzePath(
              policy.paths.singleWhere((path) => path.name == blockName),
            );
            expect(
              path.selector.conditions.map((condition) => condition.kind),
              [ConditionKind.domain, ConditionKind.ip],
            );
            expect(
              path.selector.conditions.map((condition) => condition.value),
              [_blockedHost, addressOnly.address],
            );
            expect(path.exit.exit, ExitKind.block);
            debugPrint('Graph domain or IPv4 block saved.');
            await tester.tap(
              find.descendant(
                of: find.byType(NavigationBar),
                matching: find.text('Home'),
              ),
            );
            await tester.pumpAndSettle();
            if (testCancelConnect) {
              final power = find.byKey(const Key('connectionButton'));
              await tester.tap(power);
              await tester.pump();
              try {
                final deadline = DateTime.now().add(
                  const Duration(seconds: 20),
                );
                var processStarted = false;
                while (controller.canCancelConnect &&
                    DateTime.now().isBefore(deadline)) {
                  processStarted = await _runsInstalledXray(temp);
                  if (processStarted) break;
                  await tester.pump(const Duration(milliseconds: 100));
                }
                expect(processStarted, isTrue);
                expect(find.text('Cancel'), findsOneWidget);
                await tester.tap(power);
                await tester.pumpAndSettle(
                  const Duration(milliseconds: 100),
                  EnginePhase.sendSemanticsUpdate,
                  const Duration(seconds: 30),
                );
                expect(controller.status, ConnectionStatus.disconnected);
                expect(await _runsInstalledXray(temp), isFalse);
                expect(await _zapretProcessCount(), 0);
                expect(await findWindowsPhysicalInterface(), baseRoute);
                debugPrint(
                  'Cancelling startup stopped both cores and restored the physical route.',
                );
              } finally {
                if (controller.canCancelConnect) {
                  controller.cancelConnect();
                  await tester.pumpAndSettle();
                }
              }
            }
            await tester.tap(find.text('Connect'));
            await tester.pumpAndSettle(
              const Duration(milliseconds: 100),
              EnginePhase.sendSemanticsUpdate,
              const Duration(seconds: 70),
            );
            expect(
              controller.status,
              ConnectionStatus.connected,
              reason: controller.error,
            );
            expect(find.text('Connected'), findsOneWidget);
            final captureHosts = await File(
              '${temp.path}/zapret/selected-hosts.txt',
            ).readAsLines();
            expect(
              [
                _directHost,
                'youtube.com',
                'googlevideo.com',
              ].every(captureHosts.contains),
              isTrue,
            );
            expect(captureHosts.contains(_plainDirectHost), isFalse);
            expect(captureHosts.contains('youtu.be'), isFalse);
            if (testZapretProxyExit) {
              expect(
                captureHosts.contains(
                  '^${controller.profiles.first.serverName.trim().toLowerCase()}',
                ),
                isTrue,
                reason: 'The active hostlist must include the exact outer REALITY hostname.',
              );
              expect(captureHosts.contains(_proxyHost), isFalse);
              debugPrint(
                'Zapret selected the outer REALITY hostname for the shared proxy exit.',
              );
            }
            debugPrint(
              'Zapret capture excluded the shadowed path and group suffix.',
            );
          } else {
            final profile = await _loadProfile(fixture);
            policy = policyFor(profile);
            await backend.connect(compileXrayConfig(policy, [profile]));
          }
          expect(
            await _runsInstalledXray(temp),
            isTrue,
            reason:
                'Connect must start Xray from the verified support directory.',
          );
          debugPrint('The verified Xray process is running from app storage.');
          expect(
            await _ipv6ProbeRoute() == 'uni-vpn',
            isTrue,
            reason: 'The active TUN must own the selected IPv6 probe route.',
          );
          debugPrint('Windows IPv6 probe selects TUN.');
          if (testDns) connectedDns = await _checkDns('connected');
          if (ipv6Destination != null) {
            expect(
              await _ipv6ProbeRoute(ipv6Destination) == 'uni-vpn',
              isTrue,
              reason: 'The IPv6 HTTPS endpoint must use TUN.',
            );
            connectedIPv6 = await _publicIPv6(ipv6Destination, 'through VLESS');
          }
          final zapretPhases = <String, bool>{};
          final stunPhases = <String, bool>{};
          final serviceProbe = createZapretProbe();
          if (testReferenceGraph) {
            final discordHttps = await serviceProbe.check(ZapretTarget.discord);
            debugPrint(
              'Reference graph Discord HTTPS: ${discordHttps == null ? 'failed' : 'passed'}.',
            );
            expect(
              discordHttps,
              isNotNull,
              reason: 'Discord HTTPS must work through the reference graph.',
            );
          }
          if (withZapret && !appOrder) {
            zapretPhases['before'] = await _checkZapretPhase(
              serviceProbe,
              strategy,
              'before',
              directBaseline,
              proxyBaseline,
            );
            stunPhases['before'] = await _checkStunPhase(
              stunServer,
              stunBaseline,
              'before',
              baseRoute,
            );
            await zapret.start(
              ZapretPlan.fromPolicy(policy)!,
              version: _zapretVersion,
              strategy: strategy,
            );
          } else if (!withZapret) {
            expect(
              await _publicIPv4(_directHost) == directBaseline,
              isTrue,
              reason: 'The explicit Direct path must preserve its public IPv4.',
            );
          }
          try {
            if (testRollback) {
              expect(
                await _runsRollbackExecutable(temp),
                isTrue,
                reason: 'Connect must run the selected older Winws executable.',
              );
              debugPrint('The selected older Zapret process is running.');
            }
            if (withZapret) {
              zapretPhases['during'] = await _checkZapretPhase(
                serviceProbe,
                strategy,
                'during',
                directBaseline,
                proxyBaseline,
                requireYouTube: appOrder,
              );
            } else {
              expect(
                await _publicIPv4(_proxyHost) != proxyBaseline,
                isTrue,
                reason: 'The explicit VLESS path must change its public IPv4.',
              );
            }
            final traffic = backend.coreDiagnostics.trafficLog;
            if (testStunProcess) traffic.setRecording(true);
            try {
              stunPhases['during'] = await _checkStunPhase(
                stunServer,
                stunBaseline,
                withZapret ? 'during' : 'TUN',
                baseRoute,
              );
              if (testStunProcess) {
                final destination = 'udp:${stunServer.address}:3478';
                bool observedProxy() => traffic.entries.any(
                  (entry) =>
                      entry.destination == destination &&
                      entry.route == 'Proxy',
                );
                final deadline = DateTime.now().add(const Duration(seconds: 2));
                while (!observedProxy() && DateTime.now().isBefore(deadline)) {
                  await Future<void>.delayed(const Duration(milliseconds: 50));
                }
                expect(
                  observedProxy(),
                  isTrue,
                  reason:
                      'UDP from the matched process must log a Proxy decision.',
                );
                debugPrint(
                  'The process-only route logged Proxy for the UDP probe.',
                );
              }
            } finally {
              if (testStunProcess) traffic.setRecording(false);
            }
            expect(
              (await _request(_blockedHost, address: blockedAddress)).exitCode,
              anyOf(7, 28, 35, 52, 56),
              reason:
                  'The domain alternative must block its HTTPS destination.',
            );
            if (addressOnly != null) {
              expect(
                (await _request(
                  _addressOnlyHost,
                  address: addressOnly,
                )).exitCode,
                anyOf(7, 28, 35, 52, 56),
                reason:
                    'The IP alternative must block a different HTTPS hostname.',
              );
              debugPrint(
                'Windows TUN blocked domain-only and address-only matches.',
              );
            }
            if (withZapret) {
              expect(
                await _zapretProcessCount(),
                1,
                reason: 'Zapret must remain running while TUN checks traffic.',
              );
            }
          } finally {
            if (withZapret && !appOrder) {
              await zapret.stop();
              zapretPhases['after'] = await _checkZapretPhase(
                serviceProbe,
                strategy,
                'after',
                directBaseline,
                proxyBaseline,
              );
              stunPhases['after'] = await _checkStunPhase(
                stunServer,
                stunBaseline,
                'after',
                baseRoute,
              );
            }
          }
          if (withZapret) {
            expect(
              zapretPhases,
              {
                if (!appOrder) 'before': true,
                'during': true,
                if (!appOrder) 'after': true,
              },
              reason: 'The HTTPS controls must pass, including YouTube with app startup.',
            );
          }
          expect(
            stunPhases,
            {
              if (withZapret && !appOrder) 'before': true,
              'during': true,
              if (withZapret && !appOrder) 'after': true,
            },
            reason: 'Windows must select TUN and STUN must observe a different IPv4 in each phase.',
          );
          if (testTrafficLog) {
            await _verifyTrafficLog(
              tester,
              controller!,
              blockedAddress,
              zapretProxy: testZapretProxyExit,
            );
          }
          if (crashMarker != null) {
            await File(crashMarker).writeAsString('$pid\n', flush: true);
            await Future<void>.delayed(const Duration(seconds: 35));
            throw StateError(
              'The crash test supervisor did not stop the runner.',
            );
          }
        } finally {
          if (controller != null) {
            if (controller.status == ConnectionStatus.connected) {
              try {
                await tester.tap(find.text('Disconnect'));
                await tester.pumpAndSettle(
                  const Duration(milliseconds: 100),
                  EnginePhase.sendSemanticsUpdate,
                  const Duration(seconds: 30),
                );
                expect(
                  controller.status,
                  ConnectionStatus.disconnected,
                  reason: controller.error,
                );
                expect(find.text('Disconnected'), findsOneWidget);
              } finally {
                if (controller.status != ConnectionStatus.disconnected) {
                  await controller.disconnect();
                }
              }
            } else {
              await controller.disconnect();
            }
          } else {
            try {
              await backend.disconnect();
            } finally {
              if (withZapret) await zapret.stop();
            }
          }
          expect(
            await findWindowsPhysicalInterface() == baseRoute,
            isTrue,
            reason: 'Disconnect must restore the original physical route.',
          );
          expect(
            await _ipv6ProbeRoute() == baseIPv6Route,
            isTrue,
            reason: 'Disconnect must restore the original IPv6 route state.',
          );
          debugPrint('Windows IPv6 probe route restored.');
        }
        expect(
          await _publicIPv4(_proxyHost) == proxyBaseline,
          isTrue,
          reason: 'Disconnect must restore the original public IPv4.',
        );
        expect(
          (await _request(_blockedHost, address: blockedAddress)).exitCode,
          0,
          reason: 'The blocked destination must be reachable after disconnect.',
        );
        if (addressOnly != null) {
          expect(
            (await _request(_addressOnlyHost, address: addressOnly)).exitCode,
            0,
            reason: 'The address-only destination must be reachable after disconnect.',
          );
        }
        expect(
          await _checkStunPhase(
            stunServer,
            stunBaseline,
            'disconnected',
            baseRoute,
            expectTun: false,
          ),
          isTrue,
          reason: 'Disconnect must restore the STUN route and public IPv4.',
        );
        if (ipv6Destination != null) {
          expect(
            await _publicIPv6(ipv6Destination, 'disconnected') ==
                ipv6EgressBaseline,
            isTrue,
            reason: 'Disconnect must restore the baseline IPv6 egress.',
          );
          expect(
            connectedIPv6 != null && connectedIPv6 != ipv6EgressBaseline,
            isTrue,
            reason: 'An IPv6 HTTPS request through VLESS must return a different public IPv6.',
          );
        }
        if (testDns) {
          expect(
            await _checkDns('disconnected'),
            dnsBaseline,
            reason: 'Disconnect must restore baseline DNS reachability.',
          );
          expect(
            connectedDns!.values,
            everyElement(isTrue),
            reason: 'Both configured resolvers must answer over UDP and TCP while connected.',
          );
        }
      } finally {
        if (controller != null) {
          await tester.pumpWidget(const SizedBox.shrink());
          controller.subscriptionClient.close();
          controller.dispose();
        }
        await temp.delete(recursive: true);
      }
      if (withZapret) expect(await _zapretProcessCount(), 0);
    },
    skip: !Platform.isWindows || !enabled,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
