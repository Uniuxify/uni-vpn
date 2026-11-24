import 'dart:io';

import 'zapret_strategy_test.dart';

class DirectHttpsZapretProbe implements ZapretProbe {
  static final _targets = {
    ZapretTarget.discord: Uri.parse('https://discord.com/api/v10/gateway'),
    ZapretTarget.youtube: Uri.parse('https://www.youtube.com/generate_204'),
  };

  @override
  Future<Duration?> check(ZapretTarget target) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..findProxy = (_) => 'DIRECT';
    final elapsed = Stopwatch()..start();
    try {
      final request = await client
          .getUrl(_targets[target]!)
          .timeout(const Duration(seconds: 8));
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      await response.drain<void>().timeout(const Duration(seconds: 8));
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      return elapsed.elapsed;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

ZapretProbe createZapretProbe() => DirectHttpsZapretProbe();
