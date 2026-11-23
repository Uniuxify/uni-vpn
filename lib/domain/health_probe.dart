Map<String, Object?> addHealthProbe(
  Map<String, Object?> configuration, {
  required int port,
}) {
  if (port < 1 || port > 65535) {
    throw const FormatException('Invalid health probe port.');
  }
  final outbounds = configuration['outbounds'] as List<Map<String, Object?>>;
  final routing = Map<String, Object?>.of(
    configuration['routing'] as Map<String, Object?>,
  );
  final rules = List<Map<String, Object?>>.of(
    routing['rules'] as List<Map<String, Object?>>,
  );
  final defaultTag = rules.last['outboundTag'] as String?;
  final preferredTag = defaultTag != null && defaultTag.startsWith('vless:')
      ? defaultTag
      : null;
  final proxy = outbounds
      .where(
        (outbound) =>
            (outbound['tag'] as String).startsWith('vless:') &&
            (preferredTag == null || outbound['tag'] == preferredTag),
      )
      .firstOrNull;
  if (proxy == null) {
    throw const FormatException('Add an active VLESS route before connecting.');
  }
  final inbounds = List<Map<String, Object?>>.of(
    configuration['inbounds'] as List<Map<String, Object?>>,
  );
  inbounds.add({
    'tag': 'health-http',
    'listen': '127.0.0.1',
    'port': port,
    'protocol': 'http',
  });
  rules.insert(0, {
    'type': 'field',
    'inboundTag': ['health-http'],
    'outboundTag': proxy['tag'],
  });
  routing['rules'] = rules;
  return {...configuration, 'inbounds': inbounds, 'routing': routing};
}
