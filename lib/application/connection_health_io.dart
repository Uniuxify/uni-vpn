import 'dart:io';

Future<void> checkConnectionHealth(
  int proxyPort, {
  required bool useVless,
}) async {
  final client = HttpClient();
  client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
  client.connectionTimeout = const Duration(seconds: 8);
  HttpServer? localTarget;
  try {
    final Uri target;
    if (useVless) {
      target = Uri.parse('https://www.gstatic.com/generate_204');
    } else {
      localTarget = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      localTarget.listen((request) async {
        try {
          request.response.statusCode = HttpStatus.noContent;
          await request.response.close();
        } catch (_) {
          // The client may disconnect while the local health target responds.
        }
      });
      target = Uri.parse('http://127.0.0.1:${localTarget.port}/health');
    }
    final request = await client
        .getUrl(target)
        .timeout(const Duration(seconds: 10));
    final response = await request.close().timeout(const Duration(seconds: 10));
    await response.drain<void>();
    if (response.statusCode != HttpStatus.noContent) {
      throw StateError('Unexpected health check response.');
    }
  } catch (_) {
    throw StateError(
      useVless
          ? 'VLESS health check failed. Verify the profile and server.'
          : 'Local direct health check failed. Verify Xray startup.',
    );
  } finally {
    client.close(force: true);
    await localTarget?.close(force: true);
  }
}
