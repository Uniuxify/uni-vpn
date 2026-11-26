import '../domain/zapret_release.dart';
import '../domain/zapret_plan.dart';
import 'zapret_manager.dart';

class WebZapretManager implements ZapretManager {
  @override
  Stream<String> get unexpectedExits => const Stream<String>.empty();

  @override
  Future<ZapretRelease> checkLatest() async =>
      throw StateError('Zapret is available on Windows only.');
  @override
  Future<List<String>> installedVersions() async => [];
  @override
  Future<void> install(ZapretRelease release) async =>
      throw StateError('Zapret is available on Windows only.');
  @override
  Future<List<String>> strategies(String version) async => [];
  @override
  Future<void> prepareStrategyTests() async =>
      throw StateError('Zapret is available on Windows only.');
  @override
  Future<void> start(
    ZapretPlan plan, {
    required String version,
    required String strategy,
    bool bindToPhysicalInterface = false,
  }) async => throw StateError('Zapret is available on Windows only.');
  @override
  Future<void> stop() async {}
}

ZapretManager createZapretManager() => WebZapretManager();
