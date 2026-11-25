import 'dart:convert';
import 'dart:typed_data';

import 'ip_address.dart';
import 'route_inspector.dart';

// A bounded protobuf reader for the pinned Xray geodata schema. Unknown fields
// are skipped; unsupported matching semantics remain explicitly uncertain.
Iterable<({int number, Object value})> _fields(Uint8List data) sync* {
  var offset = 0;
  int integer() {
    var result = 0;
    for (var shift = 0; shift < 35; shift += 7) {
      if (offset >= data.length) {
        throw const FormatException('Truncated geodata.');
      }
      final byte = data[offset++];
      result |= (byte & 127) << shift;
      if (byte < 128) return result;
    }
    throw const FormatException('Oversized geodata integer.');
  }

  while (offset < data.length) {
    final tag = integer();
    if (tag >> 3 == 0) throw const FormatException('Invalid geodata field.');
    final wire = tag & 7;
    if (wire == 0) {
      yield (number: tag >> 3, value: integer());
    } else if (wire == 2 || wire == 1 || wire == 5) {
      final length = wire == 2
          ? integer()
          : wire == 1
          ? 8
          : 4;
      if (length > data.length - offset) {
        throw const FormatException('Truncated geodata field.');
      }
      final value = Uint8List.sublistView(data, offset, offset + length);
      offset += length;
      if (wire == 2) yield (number: tag >> 3, value: value);
    } else {
      throw const FormatException('Unsupported geodata encoding.');
    }
  }
}

Uint8List? _category(Uint8List data, String code) {
  if (data.length > 64 * 1024 * 1024) {
    throw const FormatException('Geodata is too large.');
  }
  for (final field in _fields(data)) {
    if (field.number != 1 || field.value is! Uint8List) continue;
    final entry = field.value as Uint8List;
    for (final item in _fields(entry)) {
      if (item.number == 1 &&
          item.value is Uint8List &&
          utf8.decode(item.value as Uint8List).toLowerCase() ==
              code.toLowerCase()) {
        return entry;
      }
    }
  }
  return null;
}

class GeoSiteCategory {
  GeoSiteCategory._(this._domains);
  final List<(int, String)> _domains;

  static GeoSiteCategory? read(Uint8List bytes, String code) {
    final entry = _category(bytes, code);
    if (entry == null) return null;
    final domains = <(int, String)>[];
    for (final field in _fields(entry)) {
      if (field.number != 2 || field.value is! Uint8List) continue;
      var type = 0;
      String? value;
      for (final item in _fields(field.value as Uint8List)) {
        if (item.number == 1 && item.value is int) type = item.value as int;
        if (item.number == 2 && item.value is Uint8List) {
          value = utf8.decode(item.value as Uint8List).toLowerCase();
        }
      }
      if (value == null || value.isEmpty) {
        throw const FormatException('Invalid geosite entry.');
      }
      domains.add((type, value));
    }
    return GeoSiteCategory._(domains);
  }

  RouteMatch matches(String domain) {
    final host = domain.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    var unknown = false;
    for (final (type, value) in _domains) {
      if (type == 0 && host.contains(value) ||
          type == 2 && (host == value || host.endsWith('.$value')) ||
          type == 3 && host == value) {
        return RouteMatch.yes;
      }
      if (type != 0 && type != 2 && type != 3) unknown = true;
    }
    // Xray uses Go/RE2 regex semantics; do not approximate them with Dart regex.
    return unknown ? RouteMatch.unknown : RouteMatch.no;
  }
}

class GeoIpCategory {
  GeoIpCategory._(this._networks, this._reverse);
  final List<(Uint8List, int)> _networks;
  final bool _reverse;

  static GeoIpCategory? read(Uint8List bytes, String code) {
    final entry = _category(bytes, code);
    if (entry == null) return null;
    final networks = <(Uint8List, int)>[];
    var reverse = false;
    for (final field in _fields(entry)) {
      if (field.number == 3 && field.value is int) reverse = field.value != 0;
      if (field.number != 2 || field.value is! Uint8List) continue;
      Uint8List? address;
      var prefix = 0;
      for (final item in _fields(field.value as Uint8List)) {
        if (item.number == 1 && item.value is Uint8List) {
          address = item.value as Uint8List;
        }
        if (item.number == 2 && item.value is int) prefix = item.value as int;
      }
      if (address == null ||
          ![4, 16].contains(address.length) ||
          prefix > address.length * 8) {
        throw const FormatException('Invalid geoip network.');
      }
      networks.add((address, prefix));
    }
    return GeoIpCategory._(networks, reverse);
  }

  RouteMatch matches(String ip) {
    final address = parseIpAddress(ip);
    if (address == null || _reverse) return RouteMatch.unknown;
    for (final (network, prefix) in _networks) {
      if (address.length != network.length) continue;
      var match = true;
      for (var index = 0; index < address.length; index++) {
        final bits = (prefix - index * 8).clamp(0, 8);
        final mask = (255 << (8 - bits)) & 255;
        if (address[index] & mask != network[index] & mask) {
          match = false;
          break;
        }
      }
      if (match) return RouteMatch.yes;
    }
    return RouteMatch.no;
  }
}
