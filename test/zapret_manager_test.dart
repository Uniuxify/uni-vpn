import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:uni_vpn_client/application/zapret_manager_io.dart';

void main() {
  test(
    'Zapret manager reads only the official release API and digest',
    () async {
      final client = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://api.github.com/repos/Flowseal/zapret-discord-youtube/releases/latest',
        );
        return http.Response(
          jsonEncode({
            'tag_name': '1.10.4',
            'draft': false,
            'prerelease': false,
            'assets': [
              {
                'name': 'zapret-discord-youtube-1.10.4.zip',
                'digest': 'sha256:${'a' * 64}',
                'size': 1518649,
              },
            ],
          }),
          200,
        );
      });
      final release = await WindowsZapretManager(client: client).checkLatest();
      expect(release.version, '1.10.4');
      expect(release.sha256, 'a' * 64);
      client.close();
    },
  );

  test('Zapret manager does not follow a release redirect', () async {
    final client = MockClient(
      (request) async =>
          http.Response('', 302, headers: {'location': 'https://example.com'}),
    );
    await expectLater(
      WindowsZapretManager(client: client).checkLatest(),
      throwsStateError,
    );
    client.close();
  });
}
