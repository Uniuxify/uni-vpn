import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../domain/policy.dart';
import '../domain/profile.dart';
import '../domain/routing_profiles.dart';
import 'repository.dart';
import 'credential_store_io.dart';

class WindowsRepository implements AppRepository {
  WindowsRepository({
    FlutterSecureStorage? secureStorage,
    Future<Directory> Function()? supportDirectory,
  }) : secureStorage = secureStorage ?? const FlutterSecureStorage(),
       _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  final FlutterSecureStorage secureStorage;
  final Future<Directory> Function() _supportDirectory;

  Future<CredentialStore> get _credentials async {
    final directory = await _supportDirectory();
    return CredentialStore(
      pointer: File(
        '${directory.path}${Platform.pathSeparator}credential-state.json',
      ),
      readSecret: (key) => secureStorage.read(key: key),
      writeSecret: (key, value) => secureStorage.write(key: key, value: value),
    );
  }

  Future<File> get _policyFile async {
    final directory = await _supportDirectory();
    await directory.create(recursive: true);
    return File('${directory.path}${Platform.pathSeparator}policy.json');
  }

  Future<File> get _routingProfilesFile async {
    final directory = await _supportDirectory();
    await directory.create(recursive: true);
    return File(
      '${directory.path}${Platform.pathSeparator}routing-profiles.json',
    );
  }

  @override
  Future<RoutingProfiles?> loadRoutingProfiles() async {
    final file = await _routingProfilesFile;
    if (!await file.exists()) return null;
    if (await file.length() > 4000000) {
      throw const FormatException('Routing profiles are too large.');
    }
    return RoutingProfiles.fromJson(
      jsonDecode(await file.readAsString()) as Map<String, dynamic>,
    );
  }

  @override
  Future<void> saveRoutingProfiles(RoutingProfiles profiles) async {
    final file = await _routingProfilesFile;
    final content = utf8.encode(jsonEncode(profiles.toJson()));
    if (content.length > 4000000) {
      throw const FormatException('Routing profiles are too large.');
    }
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsBytes(content, flush: true);
    await temporary.rename(file.path);
  }

  Future<File> get _strategyFile async {
    final directory = await _supportDirectory();
    await directory.create(recursive: true);
    return File(
      '${directory.path}${Platform.pathSeparator}zapret-strategy.txt',
    );
  }

  @override
  Future<RoutingPolicy> loadPolicy() async =>
      await loadLegacyPolicy() ?? const RoutingPolicy();

  @override
  Future<RoutingPolicy?> loadLegacyPolicy() async {
    final file = await _policyFile;
    if (!await file.exists()) return null;
    final policy = RoutingPolicy.fromJson(
      jsonDecode(await file.readAsString()) as Map<String, dynamic>,
    );
    validatePolicy(policy);
    return policy;
  }

  @override
  Future<RoutingPolicy?> loadPreviousPolicy() async {
    final file = File('${(await _policyFile).path}.previous.json');
    if (!await file.exists()) return null;
    final policy = RoutingPolicy.fromJson(
      jsonDecode(await file.readAsString()) as Map<String, dynamic>,
    );
    validatePolicy(policy);
    return policy;
  }

  @override
  Future<void> savePolicy(RoutingPolicy policy) async {
    validatePolicy(policy);
    final file = await _policyFile;
    final content = jsonEncode(policy.toJson());
    if (content.length > 1000000) {
      throw const FormatException('Routing policy is too large.');
    }
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(content, flush: true);
    if (await file.exists()) {
      final previous = await loadPolicy();
      if (!sameRoutingPolicy(previous, policy)) {
        final backup = File('${file.path}.previous.json');
        final staging = File('${backup.path}.tmp');
        await staging.writeAsString(jsonEncode(previous.toJson()), flush: true);
        await staging.rename(backup.path);
      }
    }
    await temporary.rename(file.path);
  }

  @override
  Future<List<VlessProfile>> loadProfiles() async {
    return (await (await _credentials).load()).profiles;
  }

  @override
  Future<void> saveProfiles(List<VlessProfile> profiles) async {
    final store = await _credentials;
    final previous = await store.load();
    await store.save(CredentialState(profiles, previous.subscriptionUrl));
  }

  @override
  Future<String?> loadSubscriptionUrl() async =>
      (await (await _credentials).load()).subscriptionUrl;

  @override
  Future<void> saveSubscriptionUrl(String? url) async {
    final store = await _credentials;
    final previous = await store.load();
    await store.save(CredentialState(previous.profiles, url));
  }

  @override
  Future<void> saveSubscriptionState(
    List<VlessProfile> profiles,
    String url,
  ) async {
    await (await _credentials).save(CredentialState(profiles, url));
  }

  @override
  Future<String?> loadZapretStrategy() async {
    final file = await _strategyFile;
    return await file.exists() ? (await file.readAsString()).trim() : null;
  }

  @override
  Future<void> saveZapretStrategy(String strategy) async {
    if (!RegExp(
      r'^general(?: \([A-Z0-9 ]+\))?\.bat$',
      caseSensitive: false,
    ).hasMatch(strategy)) {
      throw const FormatException('Invalid Zapret strategy name.');
    }
    final file = await _strategyFile;
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(strategy, flush: true);
    await temporary.rename(file.path);
  }

  Future<File> get _zapretVersionFile async {
    final directory = await _supportDirectory();
    await directory.create(recursive: true);
    return File('${directory.path}/zapret-version.txt');
  }

  @override
  Future<String?> loadZapretVersion() async {
    final file = await _zapretVersionFile;
    return await file.exists() ? (await file.readAsString()).trim() : null;
  }

  @override
  Future<void> saveZapretVersion(String version) async {
    if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
      throw const FormatException('Invalid Zapret version.');
    }
    final file = await _zapretVersionFile;
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(version, flush: true);
    await temporary.rename(file.path);
  }
}

AppRepository createRepository() => WindowsRepository();
