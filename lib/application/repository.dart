import 'repository_io.dart'
    if (dart.library.html) 'repository_web.dart'
    as implementation;

import '../domain/policy.dart';
import '../domain/profile.dart';

abstract interface class AppRepository {
  Future<RoutingPolicy> loadPolicy();
  Future<void> savePolicy(RoutingPolicy policy);
  Future<List<VlessProfile>> loadProfiles();
  Future<void> saveProfiles(List<VlessProfile> profiles);
  Future<String?> loadSubscriptionUrl();
  Future<void> saveSubscriptionUrl(String? url);
}

class MemoryRepository implements AppRepository {
  RoutingPolicy policy = const RoutingPolicy();
  List<VlessProfile> profiles = [];
  String? subscriptionUrl;

  @override
  Future<RoutingPolicy> loadPolicy() async => policy;
  @override
  Future<void> savePolicy(RoutingPolicy value) async {
    policy = value;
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
}

AppRepository createRepository() => implementation.createRepository();
