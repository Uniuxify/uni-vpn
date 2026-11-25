import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/credential_store_io.dart';
import 'package:uni_vpn_client/domain/profile.dart';

void main() {
  test('Credential slots preserve the active snapshot across partial writes and pointer failures', () async {
    final root = await Directory.systemTemp.createTemp('uni-vpn-credential-');
    addTearDown(() => root.delete(recursive: true));
    final pointer = File('${root.path}/credential-state.json');
    final profile = parseVlessUri(
      'vless://123e4567-e89b-12d3-a456-426614174000@vpn.example.com:443?security=reality&sni=front.example.com&pbk=public-key&sid=abcd&type=tcp#Old',
    );
    final old = CredentialState([profile], 'https://example.com/old-fixture');
    final next = CredentialState([], 'https://example.com/new-fixture');
    final values = <String, String>{
      'profiles': jsonEncode([profile.toJson()]),
      'subscription_url': old.subscriptionUrl!,
    };
    var failure = '';
    CredentialStore store() => CredentialStore(
      pointer: pointer,
      readSecret: (key) async => values[key],
      writeSecret: (key, value) async {
        values[key] = failure.isEmpty ? value : 'partial-fixture';
        if (failure == 'throw') throw StateError('fake-sensitive-detail');
      },
    );
    expect((await store().load()).toJson(), old.toJson());
    await store().save(old);
    for (final mode in ['throw', 'corrupt']) {
      failure = mode;
      await expectLater(
        store().save(next),
        throwsA(
          predicate(
            (e) =>
                e is StateError &&
                !e.toString().contains('fake-sensitive-detail'),
          ),
        ),
      );
      expect((await store().load()).toJson(), old.toJson());
    }
    failure = '';
    final obstruction = await Directory('${pointer.path}.tmp').create();
    await expectLater(store().save(next), throwsStateError);
    expect((await store().load()).toJson(), old.toJson());
    await obstruction.delete();
    await store().save(next);
    expect((await store().load()).toJson(), next.toJson());
    final publicPointer = await pointer.readAsString();
    expect((jsonDecode(publicPointer) as Map).keys.toSet(), {
      'version',
      'slot',
    });
    expect(publicPointer, isNot(contains('example.com')));
    await pointer.writeAsString('{bad-pointer');
    await expectLater(store().load(), throwsStateError);
  });
}
