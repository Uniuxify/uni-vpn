import '../domain/service_groups.dart';
import '../domain/zapret_plan.dart';
import 'zapret_manager.dart';
import 'zapret_probe_io.dart'
    if (dart.library.html) 'zapret_probe_web.dart'
    as implementation;

enum ZapretTarget { discord, youtube }

abstract interface class ZapretProbe {
  Future<Duration?> check(ZapretTarget target);
}

ZapretProbe createZapretProbe() => implementation.createZapretProbe();

class ZapretTestCleanupFailure extends StateError {
  ZapretTestCleanupFailure()
    : super('Zapret test cleanup failed. Open Home and select Retry cleanup.');
}

class ZapretStrategyResult {
  const ZapretStrategyResult({
    required this.strategy,
    required this.checks,
    this.error,
  });

  final String strategy;
  final Map<ZapretTarget, Duration?> checks;
  final String? error;

  int get successes =>
      checks.values.where((duration) => duration != null).length;
  int get totalMilliseconds => checks.values.whereType<Duration>().fold(
    0,
    (sum, duration) => sum + duration.inMilliseconds,
  );
}

class ZapretTestReport {
  const ZapretTestReport({required this.baseline, required this.results});

  final Map<ZapretTarget, Duration?> baseline;
  final List<ZapretStrategyResult> results;

  String? get recommendedStrategy {
    final baselineSuccesses = baseline.values
        .where((value) => value != null)
        .length;
    final eligible =
        results
            .where(
              (result) =>
                  result.error == null &&
                  result.successes == ZapretTarget.values.length &&
                  result.successes > baselineSuccesses,
            )
            .toList()
          ..sort((a, b) {
            final bySuccess = b.successes.compareTo(a.successes);
            return bySuccess != 0
                ? bySuccess
                : a.totalMilliseconds.compareTo(b.totalMilliseconds);
          });
    return eligible.firstOrNull?.strategy;
  }
}

class ZapretStrategyTester {
  ZapretStrategyTester({required this.manager, required this.probe});

  final ZapretManager manager;
  final ZapretProbe probe;

  Future<ZapretTestReport> testAll({
    required String version,
    required List<String> strategies,
    void Function(String)? onProgress,
    void Function(ZapretTestReport)? onReport,
    bool Function()? shouldStop,
  }) async {
    if (strategies.isEmpty) {
      throw StateError('No Zapret strategies are installed.');
    }
    await manager.prepareStrategyTests();
    final checks = <ZapretTarget, Duration?>{};
    final results = <ZapretStrategyResult>[];
    ZapretTestReport snapshot() => ZapretTestReport(
      baseline: Map.unmodifiable(checks),
      results: List.unmodifiable(results),
    );
    onProgress?.call('Checking direct access');
    for (final target in ZapretTarget.values) {
      if (shouldStop?.call() == true) break;
      checks[target] = await probe.check(target);
      onReport?.call(snapshot());
    }
    final plan = ZapretPlan(
      {
        for (final target in ZapretTarget.values)
          ...serviceGroupById(target.name)!.domainSuffixes,
      }.toList()..sort(),
    );
    for (var index = 0; index < strategies.length; index++) {
      if (shouldStop?.call() == true) break;
      final strategy = strategies[index];
      onProgress?.call('Testing ${index + 1}/${strategies.length}: $strategy');
      final outcomes = <ZapretTarget, Duration?>{};
      String? error;
      String? unexpectedExit;
      final exitSubscription = manager.unexpectedExits.listen((message) {
        unexpectedExit = message;
      });
      try {
        await manager.start(
          plan,
          version: version,
          strategy: strategy,
          bindToPhysicalInterface: true,
        );
        for (final target in ZapretTarget.values) {
          if (shouldStop?.call() == true) break;
          outcomes[target] = await probe.check(target);
        }
        error = unexpectedExit;
      } catch (failure) {
        error = failure is FormatException
            ? failure.message
            : failure.toString();
      } finally {
        try {
          await manager.stop();
        } catch (_) {
          throw ZapretTestCleanupFailure();
        } finally {
          await exitSubscription.cancel();
        }
      }
      results.add(
        ZapretStrategyResult(
          strategy: strategy,
          checks: Map.unmodifiable(outcomes),
          error: error,
        ),
      );
      onReport?.call(snapshot());
    }
    return snapshot();
  }
}
