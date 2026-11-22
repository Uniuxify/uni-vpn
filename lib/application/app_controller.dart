import 'package:flutter/foundation.dart';

import '../domain/policy.dart';
import '../domain/profile.dart';
import '../domain/subscription.dart';
import '../domain/xray_config.dart';
import 'backend.dart';
import 'repository.dart';
import 'subscription_client.dart';

enum ConnectionStatus {
  disconnected,
  preparing,
  connecting,
  connected,
  disconnecting,
  error,
}

class AppController extends ChangeNotifier {
  AppController({
    required this.repository,
    required this.backend,
    SubscriptionClient? subscriptionClient,
  }) : subscriptionClient = subscriptionClient ?? SubscriptionClient();

  final AppRepository repository;
  final VpnBackend backend;
  final SubscriptionClient subscriptionClient;
  RoutingPolicy policy = const RoutingPolicy();
  List<VlessProfile> profiles = [];
  String? subscriptionUrl;
  ConnectionStatus status = ConnectionStatus.disconnected;
  String error = '';
  bool busy = false;

  Future<void> initialize() async {
    policy = await repository.loadPolicy();
    profiles = await repository.loadProfiles();
    subscriptionUrl = await repository.loadSubscriptionUrl();
    notifyListeners();
  }

  Future<int> importSubscription(String url) async {
    if (status == ConnectionStatus.connected || busy) {
      throw StateError('Disconnect before changing profiles.');
    }
    parseSubscriptionUrl(url);
    final fetched = await subscriptionClient.fetch(url);
    final currentByEndpoint = {
      for (final profile in profiles)
        '${profile.address}:${profile.port}:${profile.userId}': profile,
    };
    final next = List<VlessProfile>.of(profiles);
    for (final profile in fetched) {
      final key = '${profile.address}:${profile.port}:${profile.userId}';
      final existing = currentByEndpoint[key];
      final replacement = existing == null
          ? profile
          : VlessProfile(
              id: existing.id,
              name: profile.name,
              address: profile.address,
              port: profile.port,
              userId: profile.userId,
              serverName: profile.serverName,
              publicKey: profile.publicKey,
              shortId: profile.shortId,
              fingerprint: profile.fingerprint,
              flow: profile.flow,
              spiderX: profile.spiderX,
            );
      if (existing == null) {
        next.add(replacement);
      } else {
        next[next.indexWhere((item) => item.id == existing.id)] = replacement;
      }
      currentByEndpoint[key] = replacement;
    }
    await repository.saveProfiles(next);
    await repository.saveSubscriptionUrl(url);
    profiles = next;
    subscriptionUrl = url;
    notifyListeners();
    return fetched.length;
  }

  Future<int> refreshSubscription() async {
    final url = subscriptionUrl;
    if (url == null) throw StateError('No subscription has been saved.');
    return importSubscription(url);
  }

  Future<void> importProfile(String uri) async {
    if (status == ConnectionStatus.connected) {
      throw StateError('Disconnect before changing profiles.');
    }
    final profile = parseVlessUri(uri);
    final copy = List<VlessProfile>.of(profiles);
    final existing = copy.indexWhere(
      (item) =>
          item.address == profile.address && item.userId == profile.userId,
    );
    final saved = existing < 0
        ? profile
        : parseVlessUri(uri, id: copy[existing].id);
    if (existing < 0) {
      copy.add(saved);
    } else {
      copy[existing] = saved;
    }
    await repository.saveProfiles(copy);
    profiles = copy;
    notifyListeners();
  }

  Future<void> savePolicy(RoutingPolicy next) async {
    if (status == ConnectionStatus.connected) {
      throw StateError('Disconnect before changing the active policy.');
    }
    validatePolicy(next);
    await repository.savePolicy(next);
    policy = next;
    notifyListeners();
  }

  Future<void> connect() async {
    if (busy || status == ConnectionStatus.connected) return;
    busy = true;
    status = ConnectionStatus.preparing;
    error = '';
    notifyListeners();
    try {
      final configuration = compileXrayConfig(policy, profiles);
      final usesZapret = policy.paths
          .where((path) => path.enabled)
          .any((path) => analyzePath(path).processor != null);
      status = ConnectionStatus.connecting;
      notifyListeners();
      await backend.connect(configuration, usesZapret: usesZapret);
      status = ConnectionStatus.connected;
    } catch (exception) {
      status = ConnectionStatus.error;
      error = exception is FormatException
          ? exception.message
          : exception.toString().replaceFirst('Bad state: ', '');
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> disconnect() async {
    if (busy) return;
    busy = true;
    status = ConnectionStatus.disconnecting;
    notifyListeners();
    try {
      await backend.disconnect();
      status = ConnectionStatus.disconnected;
      error = '';
    } catch (exception) {
      status = ConnectionStatus.error;
      error = exception.toString();
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}
