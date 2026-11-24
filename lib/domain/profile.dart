int _nextProfileId = 0;

class VlessProfile {
  const VlessProfile({
    required this.id,
    required this.name,
    required this.address,
    required this.port,
    required this.userId,
    required this.serverName,
    required this.publicKey,
    required this.shortId,
    required this.fingerprint,
    required this.flow,
    required this.spiderX,
  });

  final String id;
  final String name;
  final String address;
  final int port;
  final String userId;
  final String serverName;
  final String publicKey;
  final String shortId;
  final String fingerprint;
  final String flow;
  final String spiderX;

  String get endpoint => '$address:$port';

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'address': address,
    'port': port,
    'userId': userId,
    'serverName': serverName,
    'publicKey': publicKey,
    'shortId': shortId,
    'fingerprint': fingerprint,
    'flow': flow,
    'spiderX': spiderX,
  };

  factory VlessProfile.fromJson(Map<String, dynamic> json) => VlessProfile(
    id: json['id'] as String,
    name: json['name'] as String,
    address: json['address'] as String,
    port: json['port'] as int,
    userId: json['userId'] as String,
    serverName: json['serverName'] as String,
    publicKey: json['publicKey'] as String,
    shortId: json['shortId'] as String,
    fingerprint: json['fingerprint'] as String,
    flow: json['flow'] as String,
    spiderX: json['spiderX'] as String,
  );
}

VlessProfile parseVlessUri(String input, {String? id}) {
  final Uri uri;
  try {
    uri = Uri.parse(input.trim());
  } on FormatException {
    throw const FormatException('Invalid VLESS link.');
  }
  if (uri.scheme != 'vless') {
    throw const FormatException('Only VLESS links are supported.');
  }
  final query = uri.queryParameters;
  if (query['security'] != 'reality' ||
      !['tcp', 'raw'].contains(query['type'] ?? 'tcp')) {
    throw const FormatException(
      'This version supports VLESS + REALITY over TCP only.',
    );
  }
  final userId = Uri.decodeComponent(uri.userInfo);
  final uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );
  if (!uuid.hasMatch(userId)) {
    throw const FormatException('VLESS user ID must be a UUID.');
  }
  if (uri.host.isEmpty || !uri.hasPort || uri.port < 1 || uri.port > 65535) {
    throw const FormatException('VLESS endpoint is incomplete.');
  }
  final serverName = query['sni'] ?? '';
  final publicKey = query['pbk'] ?? '';
  final shortId = query['sid'] ?? '';
  final fingerprint = query['fp'] ?? 'chrome';
  final flow = query['flow'] ?? '';
  if (serverName.isEmpty || publicKey.isEmpty || fingerprint.isEmpty) {
    throw const FormatException(
      'REALITY server name, public key, and fingerprint are required.',
    );
  }
  if (!RegExp(
    r'^(?:[0-9a-f]{2}){0,8}$',
    caseSensitive: false,
  ).hasMatch(shortId)) {
    throw const FormatException(
      'REALITY short ID must contain zero to eight hexadecimal bytes.',
    );
  }
  if (flow.isNotEmpty &&
      !['xtls-rprx-vision', 'xtls-rprx-vision-udp443'].contains(flow)) {
    throw const FormatException('Unsupported VLESS flow.');
  }
  final name = uri.fragment.isNotEmpty
      ? Uri.decodeComponent(uri.fragment)
      : '${uri.host}:${uri.port}';
  return VlessProfile(
    id: id ?? '${DateTime.now().microsecondsSinceEpoch}-${_nextProfileId++}',
    name: name,
    address: uri.host,
    port: uri.port,
    userId: userId,
    serverName: serverName,
    publicKey: publicKey,
    shortId: shortId,
    fingerprint: fingerprint,
    flow: flow,
    spiderX: query['spx'] ?? '/',
  );
}

VlessProfile createManualVlessProfile({
  required String name,
  required String address,
  required int port,
  required String userId,
  required String serverName,
  required String publicKey,
  required String shortId,
  required String fingerprint,
  required String flow,
  required String spiderX,
  String? id,
}) {
  if (name.trim().isEmpty) {
    throw const FormatException('Profile name is required.');
  }
  if (port < 1 || port > 65535) {
    throw const FormatException('VLESS port must be between 1 and 65535.');
  }
  final uri = Uri(
    scheme: 'vless',
    userInfo: userId.trim(),
    host: address.trim(),
    port: port,
    queryParameters: {
      'security': 'reality',
      'type': 'tcp',
      'sni': serverName.trim(),
      'pbk': publicKey.trim(),
      'sid': shortId.trim(),
      'fp': fingerprint.trim(),
      'flow': flow.trim(),
      'spx': spiderX.trim(),
    },
    fragment: name.trim(),
  );
  return parseVlessUri(uri.toString(), id: id);
}
