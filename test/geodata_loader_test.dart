import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/geodata_loader.dart';
import 'package:uni_vpn_client/application/geodata_loader_io.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/route_inspector.dart';

List<int> _field(int n, List<int> bytes) => [n * 8 + 2, bytes.length, ...bytes];
void main() {
  test('Installed data resolves either category and preserves uncertainty when neither is known to match', () async {
    final root = await Directory.systemTemp.createTemp('uni-vpn-geodata-load-');
    addTearDown(() => root.delete(recursive: true));
    final siteFile = File('${root.path}/geosite.dat');
    final ipFile = File('${root.path}/geoip.dat');
    await siteFile.writeAsBytes(
      _field(1, [
        ..._field(1, 'TEST'.codeUnits),
        ..._field(2, [8, 2, ..._field(2, 'example.com'.codeUnits)]),
      ]),
    );
    await ipFile.writeAsBytes(
      _field(1, [
        ..._field(1, 'TEST'.codeUnits),
        ..._field(2, [
          ..._field(1, [192, 0, 2, 0]),
          16,
          24,
        ]),
      ]),
    );
    final path = createPath(
      name: 'Category alternatives',
      conditions: [
        const Condition(ConditionKind.geosite, ' TEST '),
        const Condition(ConditionKind.geoip, ' TEST '),
      ],
      exit: ExitKind.direct,
      priority: 0,
    );
    final policy = RoutingPolicy(paths: [path], defaultExit: ExitKind.block);
    final comparison = await File('${root.path}/comparison.exe').create();
    final loader = WindowsGeoDataLoader(
      environment: {'UNI_VPN_XRAY_PATH': comparison.path},
    );
    expect(
      await loader.source(pinnedInstalled: true),
      GeoDataSource.comparison,
    );
    final data = await loader.load(policy);
    expect(data.note, contains('2/2 categories'));
    expect(data.note, contains(GeoDataSource.comparison.description));
    expect(data.note, isNot(contains(comparison.path)));
    expect(
      inspectRoute(
        policy,
        domain: 'www.example.com',
        ip: '192.0.2.1',
        categoryMatch: data.match,
      ).winner?.id,
      path.id,
    );
    expect(
      inspectRoute(
        policy,
        domain: 'www.example.com',
        ip: '198.51.100.1',
        categoryMatch: data.match,
      ).winner?.id,
      path.id,
    );
    expect(
      inspectRoute(
        policy,
        domain: 'www.example.com',
        categoryMatch: data.match,
      ).conclusive,
      isTrue,
    );
    await ipFile.delete();
    final partial = await loader.load(policy);
    expect(partial.note, contains('1/2 categories'));
    expect(
      inspectRoute(
        policy,
        domain: 'other.test',
        ip: '192.0.2.1',
        categoryMatch: partial.match,
      ).conclusive,
      isFalse,
    );
    await siteFile.writeAsBytes([10, 99, 1]);
    expect((await loader.load(policy)).sites, isEmpty);
    await comparison.delete();
    expect(
      await loader.source(pinnedInstalled: true),
      GeoDataSource.unavailable,
    );
  });
}
