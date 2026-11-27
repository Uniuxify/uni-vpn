import 'dart:async';

import 'zapret_manager_io.dart'
    if (dart.library.html) 'zapret_manager_web.dart'
    as implementation;
import '../domain/zapret_release.dart';
import '../domain/zapret_plan.dart';

abstract interface class ZapretManager {
  Stream<String> get unexpectedExits;
  Future<ZapretRelease> checkLatest();
  Future<List<String>> installedVersions();
  Future<void> install(ZapretRelease release);
  Future<List<String>> strategies(String version);
  Future<void> prepareStrategyTests();
  Future<void> start(
    ZapretPlan plan, {
    required String version,
    required String strategy,
    bool bindToPhysicalInterface = false,
  });
  Future<void> stop();
}

class MemoryZapretManager implements ZapretManager {
  final exitEvents = StreamController<String>.broadcast();
  @override
  Stream<String> get unexpectedExits => exitEvents.stream;
  ZapretRelease? latest;
  String? installed;
  final _archivedVersions = <String>[];
  List<String> availableStrategies = [];
  ZapretPlan? lastPlan;
  bool? lastBoundToPhysicalInterface;
  String? activeStrategy;
  int startCount = 0;
  int stopCount = 0;

  @override
  Future<ZapretRelease> checkLatest() async =>
      latest ??
      const ZapretRelease(
        version: '1.10.4',
        sha256:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      );
  @override
  Future<List<String>> installedVersions() async => [
    ?installed,
    ..._archivedVersions,
  ];
  @override
  Future<void> install(ZapretRelease release) async {
    if (installed case final previous? when previous != release.version) {
      _archivedVersions.insert(0, previous);
    }
    _archivedVersions.remove(release.version);
    installed = release.version;
  }

  @override
  Future<List<String>> strategies(String version) async =>
      version == installed || _archivedVersions.contains(version)
      ? availableStrategies
      : [];
  @override
  Future<void> prepareStrategyTests() async {}
  @override
  Future<void> start(
    ZapretPlan plan, {
    required String version,
    required String strategy,
    bool bindToPhysicalInterface = false,
  }) async {
    lastPlan = plan;
    lastBoundToPhysicalInterface = bindToPhysicalInterface;
    activeStrategy = strategy;
    startCount++;
  }

  @override
  Future<void> stop() async {
    activeStrategy = null;
    stopCount++;
  }
}

ZapretManager createZapretManager() => implementation.createZapretManager();
