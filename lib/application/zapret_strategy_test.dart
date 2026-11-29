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

abstract interface class DetailedZapretProbe implements ZapretProbe {
  Future<List<ZapretCheck>> checkDetails(ZapretTarget target);
}

class ZapretCheck {
  const ZapretCheck(
    this.label,
    this.outcome,
    this.elapsed, {
    this.ping = false,
  });

  final String label;
  final String outcome;
  final Duration? elapsed;
  final bool ping;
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
    this.details = const {},
    this.error,
  });

  final String strategy;
  final Map<ZapretTarget, Duration?> checks;
  final Map<ZapretTarget, List<ZapretCheck>> details;
  final String? error;

  int get successes =>
      checks.values.where((duration) => duration != null).length;
  int get totalMilliseconds => checks.values.whereType<Duration>().fold(
    0,
    (sum, duration) => sum + duration.inMilliseconds,
  );
}

class ZapretTestReport {
  const ZapretTestReport({
    required this.baseline,
    required this.results,
    this.baselineDetails = const {},
  });

  final Map<ZapretTarget, Duration?> baseline;
  final List<ZapretStrategyResult> results;
  final Map<ZapretTarget, List<ZapretCheck>> baselineDetails;

  Set<String> _passed(
    ZapretTarget target,
    Map<ZapretTarget, Duration?> checks,
    Map<ZapretTarget, List<ZapretCheck>> details,
  ) => switch (details[target]) {
    final rows? => {
      for (final row in rows)
        if (!row.ping && row.elapsed != null) row.label,
    },
    null => {if (checks[target] != null) 'HTTPS'},
  };

  ({String strategy, int gained, int lost})? bestImprovement(
    ZapretTarget target,
  ) {
    final before = _passed(target, baseline, baselineDetails);
    ({String strategy, int gained, int lost})? best;
    for (final result in results) {
      if (result.error != null || !result.checks.containsKey(target)) continue;
      final after = _passed(target, result.checks, result.details);
      final gained = after.difference(before).length;
      final lost = before.difference(after).length;
      if (gained > 0 &&
          (best == null || gained - lost > best.gained - best.lost)) {
        best = (strategy: result.strategy, gained: gained, lost: lost);
      }
    }
    return best;
  }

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
    final baselineDetails = <ZapretTarget, List<ZapretCheck>>{};
    final results = <ZapretStrategyResult>[];
    ZapretTestReport snapshot() => ZapretTestReport(
      baseline: Map.unmodifiable(checks),
      baselineDetails: Map.unmodifiable(baselineDetails),
      results: List.unmodifiable(results),
    );
    onProgress?.call('Checking direct access');
    for (final target in ZapretTarget.values) {
      if (shouldStop?.call() == true) break;
      checks[target] = await _check(target, baselineDetails);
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
      final details = <ZapretTarget, List<ZapretCheck>>{};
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
          outcomes[target] = await _check(target, details);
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
          details: Map.unmodifiable(details),
          error: error,
        ),
      );
      onReport?.call(snapshot());
    }
    return snapshot();
  }

  Future<Duration?> _check(
    ZapretTarget target,
    Map<ZapretTarget, List<ZapretCheck>> details,
  ) async {
    final runner = probe;
    if (runner is! DetailedZapretProbe) return runner.check(target);
    final rows = await runner.checkDetails(target);
    details[target] = List.unmodifiable(rows);
    final https = rows.where((row) => !row.ping);
    if (https.isEmpty || https.any((row) => row.elapsed == null)) return null;
    return https.fold<Duration>(
      Duration.zero,
      (sum, row) => sum + row.elapsed!,
    );
  }
}
