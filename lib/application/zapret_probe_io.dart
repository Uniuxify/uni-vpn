import 'dart:async';
import 'dart:io';

import 'process_shutdown_io.dart';
import 'zapret_strategy_test.dart';

class DirectHttpsZapretProbe implements DetailedZapretProbe {
  static const _hosts = {
    ZapretTarget.discord: [
      'discord.com',
      'gateway.discord.gg',
      'cdn.discordapp.com',
      'updates.discord.com',
    ],
    ZapretTarget.youtube: [
      'www.youtube.com',
      'youtu.be',
      'i.ytimg.com',
      'redirector.googlevideo.com',
    ],
  };

  @override
  Future<List<ZapretCheck>> checkDetails(ZapretTarget target) => Future.wait([
    for (final host in _hosts[target]!) ...[
      _runCheck(host, 'HTTPS'),
      _runCheck(host, 'TLS 1.2', tls: '1.2'),
      _runCheck(host, 'TLS 1.3', tls: '1.3'),
      _runCheck(host, 'Ping', ping: true),
    ],
  ]);

  Future<ZapretCheck> _runCheck(
    String host,
    String mode, {
    String? tls,
    bool ping = false,
  }) async {
    final label = '$host · $mode';
    final elapsed = Stopwatch()..start();
    try {
      final name = ping ? 'ping.exe' : 'curl.exe';
      final systemRoot = Platform.environment['SystemRoot'];
      if (systemRoot == null) {
        return ZapretCheck(label, '$name unavailable', null, ping: ping);
      }
      final process = await Process.start('$systemRoot\\System32\\$name', [
        if (ping) ...[
          '-4',
          '-n',
          '1',
          '-w',
          '1500',
          host,
        ] else ...[
          '--disable',
          '--noproxy',
          '*',
          '--head',
          '--silent',
          '--connect-timeout',
          '3',
          '--max-time',
          '5',
          '--output',
          'NUL',
          '--write-out',
          '%{http_code}',
          if (tls != null) ...['--tlsv$tls', '--tls-max', tls],
          'https://$host/',
        ],
      ]);
      final output = SystemEncoding().decoder.bind(process.stdout).join();
      unawaited(process.stderr.drain<void>());
      final code = await process.exitCode.timeout(
        const Duration(seconds: 7),
        onTimeout: () async {
          await stopOwnedProcess(process, 'Zapret $mode probe');
          return -1;
        },
      );
      final value = (await output).trim();
      if (ping) {
        final reply = code == 0 && value.toUpperCase().contains('TTL=');
        final rtt = RegExp(
          r'([=<])\s*(\d+)\s*(?:ms|мс)',
          caseSensitive: false,
        ).firstMatch(value);
        final outcome = !reply
            ? 'No reply'
            : rtt == null
            ? 'Reply'
            : '${rtt[1] == '<' ? '<' : ''}${rtt[2]} ms';
        return ZapretCheck(
          label,
          outcome,
          reply ? elapsed.elapsed : null,
          ping: true,
        );
      }
      final status = int.tryParse(value);
      if (code == 0 && status != null && status >= 100 && status < 600) {
        return ZapretCheck(label, 'HTTP $status', elapsed.elapsed);
      }
      final outcome = switch (code) {
        -1 || 28 => 'Timed out',
        6 => 'DNS lookup failed',
        7 => 'Connection failed',
        35 => 'TLS handshake failed',
        60 => 'Certificate verification failed',
        _ => 'curl exit $code',
      };
      return ZapretCheck(label, outcome, null);
    } on ProcessException {
      return ZapretCheck(label, 'Could not start probe', null, ping: ping);
    }
  }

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
