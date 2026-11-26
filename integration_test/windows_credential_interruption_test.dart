import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:uni_vpn_client/application/credential_store_io.dart';
import 'package:uni_vpn_client/domain/profile.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final phase = Platform.environment['UNI_VPN_CREDENTIAL_INTERRUPTION_PHASE'];
  final directory = Platform.environment['UNI_VPN_CREDENTIAL_INTERRUPTION_DIR'];

  testWidgets(
    'Windows credential snapshots survive an interrupted commit',
    (tester) async {
      if (directory == null || !Directory(directory).isAbsolute) {
        throw StateError(
          'The credential interruption test needs an absolute work directory.',
        );
      }
      final root = Directory(directory);
      final prefix = root.uri.pathSegments
          .where((part) => part.isNotEmpty)
          .last;
      if (!RegExp(r'^uni-vpn-credential-interruption-[0-9a-f]{32}$')
          .hasMatch(prefix)) {
        throw StateError(
          'The credential interruption test needs an isolated key prefix.',
        );
      }
      const storage = FlutterSecureStorage();
      final checkpoint = File('${root.path}/verified-before-commit');
      final pointer = File('${root.path}/credential-state.json');
      const fixture =
          'vless://123e4567-e89b-12d3-a456-426614174000@vpn.example.test:443'
          '?security=reality&sni=front.example.test'
          '&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=abcd&type=tcp';
      final previous = CredentialState([
        parseVlessUri('$fixture#Previous', id: 'previous'),
      ], 'https://example.test/previous');
      final next = CredentialState([
        parseVlessUri('$fixture#Next', id: 'next'),
      ], 'https://example.test/next');
      String testKey(String key) => '$prefix-$key';
      CredentialStore store({bool interrupt = false}) => CredentialStore(
        pointer: pointer,
        readSecret: (key) async {
          final value = await storage.read(key: testKey(key));
          if (interrupt && key == 'credential-state-slot-b') {
            expect(value, jsonEncode(next.toJson()));
            await checkpoint.writeAsString('verified\n', flush: true);
            // Exit before CredentialStore can publish the new pointer.
            exit(77);
          }
          return value;
        },
        writeSecret: (key, value) =>
            storage.write(key: testKey(key), value: value),
      );

      if (phase == 'interrupt') {
        await store().save(previous);
        await store(interrupt: true).save(next);
        fail('The runner should exit before publishing the next snapshot.');
      } else if (phase == 'verify') {
        try {
          expect(await checkpoint.readAsString(), 'verified\n');
          expect(
            await storage.read(key: testKey('credential-state-slot-b')),
            jsonEncode(next.toJson()),
          );
          expect(
            (await store().load()).toJson(),
            previous.toJson(),
            reason: 'The uncommitted snapshot must not replace the active one.',
          );
          await store().save(next);
          expect((await store().load()).toJson(), next.toJson());
        } finally {
          for (final slot in ['a', 'b']) {
            await storage.delete(key: testKey('credential-state-slot-$slot'));
          }
        }
      } else {
        throw StateError('Unknown credential interruption phase.');
      }
    },
    skip: !Platform.isWindows || phase == null,
    timeout: const Timeout(Duration(seconds: 20)),
  );
}
