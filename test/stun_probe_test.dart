import 'package:flutter_test/flutter_test.dart';

import 'support/stun_probe.dart';

void main() {
  test('STUN probe decodes only a matching bounded IPv4 mapping', () {
    final id = List<int>.generate(12, (i) => i);
    final response = [
      1,
      1,
      0,
      20,
      0x21,
      0x12,
      0xa4,
      0x42,
      ...id,
      0x80,
      0x22,
      0,
      1,
      42,
      0,
      0,
      0,
      0,
      0x20,
      0,
      8,
      0,
      1,
      0,
      0,
      0xea,
      0x12,
      0xd5,
      0x43,
    ];
    expect(stunMappedIPv4(response, id), '203.0.113.1');
    expect(stunMappedIPv4(response, List.filled(12, 99)), isNull);
    expect(
      stunMappedIPv4(response.sublist(0, response.length - 1), id),
      isNull,
    );
    response[31] = 20; // Overrun the datagram with an attribute length.
    expect(stunMappedIPv4(response, id), isNull);
  });
}
