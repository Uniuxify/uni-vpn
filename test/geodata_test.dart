import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/domain/geodata.dart';
import 'package:uni_vpn_client/domain/route_inspector.dart';

List<int> field(int number, List<int> data) => [
  number * 8 + 2,
  data.length,
  ...data,
];
List<int> text(int number, String value) => field(number, utf8.encode(value));
List<int> domain(int type, String value) =>
    field(2, [8, type, ...text(2, value)]);
Uint8List site(List<int> entries) =>
    Uint8List.fromList(field(1, [...text(1, 'TEST'), ...entries]));

void main() {
  test(
    'Geosite matches supported forms and preserves unknown regex semantics',
    () {
      final bytes = site([
        ...domain(2, 'example.com'),
        ...domain(3, 'exact.test'),
        ...domain(0, 'keyword'),
      ]);
      final category = GeoSiteCategory.read(bytes, 'test')!;
      expect(category.matches('www.EXAMPLE.com.'), RouteMatch.yes);
      expect(category.matches('notexample.com'), RouteMatch.no);
      expect(category.matches('exact.test'), RouteMatch.yes);
      expect(category.matches('sub.exact.test'), RouteMatch.no);
      expect(category.matches('withkeyword.test'), RouteMatch.yes);
      expect(GeoSiteCategory.read(bytes, 'missing'), isNull);
      expect(
        GeoSiteCategory.read(
          site(domain(1, '.*')),
          'test',
        )!.matches('anything.test'),
        RouteMatch.unknown,
      );
      for (final malformed in [
        Uint8List.fromList([10, 20, 1]),
        Uint8List.fromList([0]),
        Uint8List.fromList([10, 128, 128, 128, 128, 128]),
      ]) {
        expect(
          () => GeoSiteCategory.read(malformed, 'test'),
          throwsFormatException,
        );
      }
    },
  );
  test('Geoip matches IPv4 and IPv6 CIDRs and rejects malformed networks', () {
    Uint8List data(List<int> address, int prefix, {bool reverse = false}) =>
        Uint8List.fromList(
          field(1, [
            ...text(1, 'TEST'),
            ...field(2, [...field(1, address), 16, prefix]),
            if (reverse) ...[24, 1],
          ]),
        );
    final ipv4 = GeoIpCategory.read(data([192, 0, 2, 128], 25), 'test')!;
    expect(ipv4.matches('192.0.2.200'), RouteMatch.yes);
    expect(ipv4.matches('192.0.2.127'), RouteMatch.no);
    final address = [0x20, 1, 0x0d, 0xb8, 0x80, 0, ...List.filled(10, 0)];
    final ipv6 = GeoIpCategory.read(data(address, 33), 'test')!;
    expect(ipv6.matches('2001:db8:ffff::1'), RouteMatch.yes);
    expect(ipv6.matches('2001:db8:7fff::1'), RouteMatch.no);
    expect(ipv6.matches('192.0.2.1'), RouteMatch.no);
    expect(
      GeoIpCategory.read(
        data([192, 0, 2, 0], 24, reverse: true),
        'test',
      )!.matches('192.0.2.1'),
      RouteMatch.unknown,
    );
    expect(
      () => GeoIpCategory.read(data([1, 2], 8), 'test'),
      throwsFormatException,
    );
  });
  final installed = File('runtime/xray/v26.10.31/geosite.dat');
  test(
    'Pinned geodata parses a real service category',
    () async {
      final category = GeoSiteCategory.read(
        await installed.readAsBytes(),
        'youtube',
      );
      expect(category, isNotNull);
      expect(category!.matches('youtube.com'), RouteMatch.yes);
      expect(
        GeoIpCategory.read(
          await File('runtime/xray/v26.10.31/geoip.dat').readAsBytes(),
          'ru',
        ),
        isNotNull,
      );
    },
    skip: !installed.existsSync()
        ? 'Pinned Xray geodata is not installed.'
        : false,
  );
}
