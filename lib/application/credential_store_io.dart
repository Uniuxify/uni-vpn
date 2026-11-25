import 'dart:convert';
import 'dart:io';

import '../domain/profile.dart';

class CredentialState {
  const CredentialState(this.profiles, this.subscriptionUrl);
  final List<VlessProfile> profiles;
  final String? subscriptionUrl;
  Map<String, Object?> toJson() => {
    'version': 1,
    'profiles': profiles.map((p) => p.toJson()).toList(),
    'subscriptionUrl': subscriptionUrl,
  };
  factory CredentialState.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1) {
      throw const FormatException('Unknown credential schema.');
    }
    return CredentialState(
      (json['profiles'] as List)
          .map((p) => VlessProfile.fromJson(p as Map<String, dynamic>))
          .toList(),
      json['subscriptionUrl'] as String?,
    );
  }
}

class CredentialStore {
  CredentialStore({
    required this.pointer,
    required this.readSecret,
    required this.writeSecret,
  });
  final File pointer;
  final Future<String?> Function(String) readSecret;
  final Future<void> Function(String, String) writeSecret;

  Future<String?> _activeSlot() async {
    if (!await pointer.exists()) return null;
    final json =
        jsonDecode(await pointer.readAsString()) as Map<String, dynamic>;
    if (json['version'] != 1 || !['a', 'b'].contains(json['slot'])) {
      throw const FormatException('Invalid credential pointer.');
    }
    return json['slot'] as String;
  }

  Future<CredentialState> load() async {
    try {
      final slot = await _activeSlot();
      if (slot == null) {
        final legacy = await readSecret('profiles');
        final profiles = legacy == null
            ? <VlessProfile>[]
            : (jsonDecode(legacy) as List)
                  .map((p) => VlessProfile.fromJson(p as Map<String, dynamic>))
                  .toList();
        return CredentialState(profiles, await readSecret('subscription_url'));
      }
      final value = await readSecret('credential-state-slot-$slot');
      if (value == null) {
        throw const FormatException('Credential slot is absent.');
      }
      return CredentialState.fromJson(
        jsonDecode(value) as Map<String, dynamic>,
      );
    } catch (_) {
      throw StateError(
        'Saved credentials could not be read. The stored data was preserved.',
      );
    }
  }

  Future<void> save(CredentialState state) async {
    try {
      final current = await _activeSlot();
      final next = current == 'a' ? 'b' : 'a';
      final key = 'credential-state-slot-$next';
      final encoded = jsonEncode(state.toJson());
      await writeSecret(key, encoded);
      if (await readSecret(key) != encoded) {
        throw StateError('Credential write verification failed.');
      }
      await pointer.parent.create(recursive: true);
      final temporary = File('${pointer.path}.tmp');
      await temporary.writeAsString(
        jsonEncode({'version': 1, 'slot': next}),
        flush: true,
      );
      await temporary.rename(pointer.path);
    } catch (_) {
      throw StateError(
        'Credentials could not be saved. The previous active state was preserved.',
      );
    }
  }
}
