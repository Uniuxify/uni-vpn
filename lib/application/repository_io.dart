import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../domain/policy.dart';
import '../domain/profile.dart';
import 'repository.dart';

class WindowsRepository implements AppRepository {
  WindowsRepository({
    FlutterSecureStorage? secureStorage,
    Future<Directory> Function()? supportDirectory,
  }) : secureStorage = secureStorage ?? const FlutterSecureStorage(),
       _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  final FlutterSecureStorage secureStorage;
  final Future<Directory> Function() _supportDirectory;

  Future<File> get _policyFile async {
    final directory = await _supportDirectory();
    await directory.create(recursive: true);
    return File('${directory.path}${Platform.pathSeparator}policy.json');
  }

  Future<File> get _strategyFile async {
    final directory = await _supportDirectory();
    await directory.create(recursive: true);
    return File(
      '${directory.path}${Platform.pathSeparator}zapret-strategy.txt',
    );
  }

  @override
  Future<RoutingPolicy> loadPolicy() async {
    final file = await _policyFile;
    if (!await file.exists()) return const RoutingPolicy();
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
    final value = await secureStorage.read(key: 'profiles');
    if (value == null) return [];
    return (jsonDecode(value) as List)
        .map((item) => VlessProfile.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<void> saveProfiles(List<VlessProfile> profiles) async {
    await secureStorage.write(
      key: 'profiles',
      value: jsonEncode(profiles.map((profile) => profile.toJson()).toList()),
    );
  }

  @override
  Future<String?> loadSubscriptionUrl() =>
      secureStorage.read(key: 'subscription_url');

  @override
  Future<void> saveSubscriptionUrl(String? url) async {
    if (url == null) {
      await secureStorage.delete(key: 'subscription_url');
    } else {
      await secureStorage.write(key: 'subscription_url', value: url);
    }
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
}

AppRepository createRepository() => WindowsRepository();
