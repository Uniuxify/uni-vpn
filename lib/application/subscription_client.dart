import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../domain/profile.dart';
import '../domain/subscription.dart';

class SubscriptionClient {
  SubscriptionClient({
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();
  final http.Client _client;
  final Duration timeout;

  Future<void> _cancel(Future<void> Function() cancel) async {
    try {
      await cancel();
    } catch (_) {
      // Transport cleanup errors can contain the private request URI too.
    }
  }

  Future<List<VlessProfile>> fetch(String url) async {
    final uri = parseSubscriptionUrl(url);
    final elapsed = Stopwatch()..start();
    final abort = Completer<void>();
    final request = http.AbortableRequest(
      'GET',
      uri,
      abortTrigger: abort.future,
    )..followRedirects = false;
    final http.StreamedResponse response;
    try {
      response = await _client
          .send(request)
          .timeout(
            timeout,
            onTimeout: () {
              abort.complete();
              throw TimeoutException(
                'Subscription response deadline exceeded.',
              );
            },
          );
    } catch (_) {
      throw StateError(
        'Could not fetch the subscription. Check the network and URL.',
      );
    }
    if (response.statusCode != 200) {
      await _cancel(
        () => response.stream.listen((_) {}, onError: (Object _) {}).cancel(),
      );
      throw StateError(
        'Subscription server returned HTTP ${response.statusCode}.',
      );
    }
    final bytes = <int>[];
    final completed = Completer<void>();
    var tooLarge = false;
    final stream = response.stream.listen(
      (chunk) {
        if (completed.isCompleted) return;
        if (bytes.length + chunk.length > 1024 * 1024) {
          tooLarge = true;
          completed.complete();
        } else {
          bytes.addAll(chunk);
        }
      },
      onError: (Object _) {
        if (!completed.isCompleted) {
          completed.completeError(StateError('Subscription stream failed.'));
        }
      },
      onDone: () {
        if (!completed.isCompleted) completed.complete();
      },
      cancelOnError: false,
    );
    try {
      final remaining = timeout - elapsed.elapsed;
      await completed.future.timeout(remaining);
    } catch (_) {
      throw StateError(
        'Could not read the subscription. Check the network and try again.',
      );
    } finally {
      await _cancel(stream.cancel);
    }
    if (tooLarge) throw const FormatException('Subscription is too large.');
    try {
      return parseSubscription(utf8.decode(bytes));
    } on FormatException {
      throw const FormatException(
        'Subscription content is invalid or unsupported.',
      );
    }
  }

  void close() => _client.close();
}
