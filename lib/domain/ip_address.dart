List<int>? parseIpAddress(String input) {
  List<int>? ipv4(String value) {
    final parts = value.split('.');
    if (parts.length != 4) return null;
    final bytes = <int>[];
    for (final part in parts) {
      if (!RegExp(r'^\d{1,3}$').hasMatch(part)) return null;
      final byte = int.parse(part);
      if (byte > 255) return null;
      bytes.add(byte);
    }
    return bytes;
  }

  if (!input.contains(':')) return ipv4(input);
  var value = input.toLowerCase();
  if (value.contains('.')) {
    final last = value.lastIndexOf(':');
    final tail = ipv4(value.substring(last + 1));
    if (tail == null) return null;
    value =
        '${value.substring(0, last + 1)}${((tail[0] << 8) | tail[1]).toRadixString(16)}:${((tail[2] << 8) | tail[3]).toRadixString(16)}';
  }
  final halves = value.split('::');
  if (halves.length > 2) return null;
  List<String> words(String part) => part.isEmpty ? [] : part.split(':');
  final left = words(halves.first);
  final right = halves.length == 2 ? words(halves.last) : <String>[];
  final count = left.length + right.length;
  if (halves.length == 1 ? count != 8 : count >= 8) return null;
  final groups = [
    ...left,
    if (halves.length == 2) ...List.filled(8 - count, '0'),
    ...right,
  ];
  final bytes = <int>[];
  for (final group in groups) {
    if (!RegExp(r'^[0-9a-f]{1,4}$').hasMatch(group)) return null;
    final word = int.parse(group, radix: 16);
    bytes.addAll([word >> 8, word & 255]);
  }
  return bytes;
}

bool ipInNetwork(String address, String network, int prefix) {
  final target = parseIpAddress(address);
  final base = parseIpAddress(network);
  if (target == null ||
      base == null ||
      target.length != base.length ||
      prefix < 0 ||
      prefix > base.length * 8) {
    return false;
  }
  for (var index = 0; index < base.length; index++) {
    final bits = (prefix - index * 8).clamp(0, 8);
    final mask = (255 << (8 - bits)) & 255;
    if ((target[index] & mask) != (base[index] & mask)) return false;
  }
  return true;
}
