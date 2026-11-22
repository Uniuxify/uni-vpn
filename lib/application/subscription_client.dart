import 'dart:convert';

import 'package:http/http.dart' as http;

import '../domain/profile.dart';
import '../domain/subscription.dart';

class SubscriptionClient {
  SubscriptionClient({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  Future<List<VlessProfile>> fetch(String url) async {
    final uri = parseSubscriptionUrl(url);
    final request = http.Request('GET', uri)..followRedirects = false;
    final http.StreamedResponse response;
    try {
      response = await _client
          .send(request)
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      throw StateError(
        'Could not fetch the subscription. Check the network and URL.',
      );
    }
    if (response.statusCode != 200) {
      throw StateError(
        'Subscription server returned HTTP ${response.statusCode}.',
      );
    }
    final bytes = <int>[];
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 15),
    )) {
      bytes.addAll(chunk);
      if (bytes.length > 1024 * 1024) {
        throw const FormatException('Subscription is too large.');
      }
    }
    return parseSubscription(utf8.decode(bytes));
  }

  void close() => _client.close();
}
