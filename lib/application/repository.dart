import 'repository_io.dart'
    if (dart.library.html) 'repository_web.dart'
    as implementation;

import '../domain/policy.dart';
import '../domain/profile.dart';
import '../domain/routing_profiles.dart';

abstract interface class AppRepository {
  Future<RoutingPolicy> loadPolicy();
  Future<RoutingPolicy?> loadLegacyPolicy();
  Future<RoutingPolicy?> loadPreviousPolicy();
  Future<void> savePolicy(RoutingPolicy policy);
  Future<RoutingProfiles?> loadRoutingProfiles();
  Future<void> saveRoutingProfiles(RoutingProfiles profiles);
  Future<List<VlessProfile>> loadProfiles();
  Future<void> saveProfiles(List<VlessProfile> profiles);
  Future<String?> loadSubscriptionUrl();
  Future<void> saveSubscriptionUrl(String? url);
  Future<void> saveSubscriptionState(List<VlessProfile> profiles, String url);
  Future<String?> loadZapretStrategy();
  Future<void> saveZapretStrategy(String strategy);
  Future<String?> loadZapretVersion();
  Future<void> saveZapretVersion(String version);
}

class MemoryRepository implements AppRepository {
  RoutingPolicy? _legacyPolicy;
  RoutingPolicy get policy => _legacyPolicy ?? const RoutingPolicy();
  set policy(RoutingPolicy value) => _legacyPolicy = value;
  RoutingPolicy? previousPolicy;
  RoutingProfiles? routingProfiles;
  List<VlessProfile> profiles = [];
  String? subscriptionUrl;
  String? zapretStrategy;
  String? zapretVersion;

  @override
  Future<RoutingPolicy> loadPolicy() async => policy;

  @override
  Future<RoutingPolicy?> loadLegacyPolicy() async => _legacyPolicy;
  @override
  Future<RoutingPolicy?> loadPreviousPolicy() async => previousPolicy;
  @override
  Future<void> savePolicy(RoutingPolicy value) async {
    if (!sameRoutingPolicy(policy, value)) previousPolicy = policy;
    policy = value;
  }

  @override
  Future<RoutingProfiles?> loadRoutingProfiles() async => routingProfiles;

  @override
  Future<void> saveRoutingProfiles(RoutingProfiles value) async {
    routingProfiles = value;
  }

  @override
  Future<List<VlessProfile>> loadProfiles() async => List.of(profiles);
  @override
  Future<void> saveProfiles(List<VlessProfile> value) async {
    profiles = List.of(value);
  }

  @override
  Future<String?> loadSubscriptionUrl() async => subscriptionUrl;
  @override
  Future<void> saveSubscriptionUrl(String? value) async {
    subscriptionUrl = value;
  }

  @override
  Future<void> saveSubscriptionState(
    List<VlessProfile> value,
    String url,
  ) async {
    profiles = List.of(value);
    subscriptionUrl = url;
  }

  @override
  Future<String?> loadZapretStrategy() async => zapretStrategy;
  @override
  Future<void> saveZapretStrategy(String value) async {
    zapretStrategy = value;
  }

  @override
  Future<String?> loadZapretVersion() async => zapretVersion;

  @override
  Future<void> saveZapretVersion(String value) async {
    zapretVersion = value;
  }
}

AppRepository createRepository() => implementation.createRepository();
