import 'dart:convert';

import 'profile.dart';

Uri parseSubscriptionUrl(String input) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment) {
    throw const FormatException(
      'Enter an HTTPS subscription URL without a fragment or embedded credentials.',
    );
  }
  return uri;
}

List<VlessProfile> parseSubscription(String body) {
  if (body.length > 1024 * 1024) {
    throw const FormatException('Subscription is too large.');
  }
  var content = body.trim();
  if (!content.contains('vless://')) {
    try {
      content = utf8.decode(base64.decode(base64.normalize(content)));
    } on FormatException {
      throw const FormatException(
        'Subscription must contain VLESS links or base64 encoded links.',
      );
    }
  }
  final profiles = <VlessProfile>[];
  for (final line in content.split(RegExp(r'\r?\n'))) {
    final value = line.trim();
    if (value.isEmpty || value.startsWith('#')) continue;
    if (!value.startsWith('vless://')) continue;
    profiles.add(parseVlessUri(value));
  }
  if (profiles.isEmpty) {
    throw const FormatException(
      'Subscription contains no supported VLESS + REALITY profiles.',
    );
  }
  return profiles;
}
