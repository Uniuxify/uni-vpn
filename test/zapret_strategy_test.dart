import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/zapret_manager.dart';
import 'package:uni_vpn_client/application/zapret_strategy_test.dart';
import 'package:uni_vpn_client/domain/zapret_plan.dart';

class _Probe implements ZapretProbe {
  _Probe(this.manager);
  final MemoryZapretManager manager;

  @override
  Future<Duration?> check(ZapretTarget target) async {
    return switch ((manager.activeStrategy, target)) {
      (null, ZapretTarget.youtube) => const Duration(milliseconds: 40),
      ('general (B).bat', _) => const Duration(milliseconds: 20),
      ('general (A).bat', ZapretTarget.discord) => const Duration(
        milliseconds: 30,
      ),
      _ => null,
    };
  }
}

class _CancelProbe implements ZapretProbe {
  _CancelProbe(this.manager, this.cancel);
  final MemoryZapretManager manager;
  final void Function() cancel;

  @override
  Future<Duration?> check(ZapretTarget target) async {
    if (manager.activeStrategy != null && target == ZapretTarget.youtube) {
      cancel();
    }
    return null;
  }
}

class _DetailedProbe extends _Probe implements DetailedZapretProbe {
  _DetailedProbe(super.manager);

  @override
  Future<List<ZapretCheck>> checkDetails(ZapretTarget target) async {
    final enabled = manager.activeStrategy != null;
    return [
      ZapretCheck(
        'HTTPS',
        enabled ? 'HTTP 200' : 'Timed out',
        enabled ? const Duration(milliseconds: 20) : null,
      ),
      if (target == ZapretTarget.youtube)
        const ZapretCheck(
          'Video HTTPS',
          'Certificate verification failed',
          null,
        ),
      const ZapretCheck('Ping', 'No reply', null, ping: true),
    ];
  }
}

class _FailingManager extends MemoryZapretManager {
  @override
  Future<void> start(
    ZapretPlan plan, {
    required String version,
    required String strategy,
    bool bindToPhysicalInterface = false,
  }) async {
    await super.start(
      plan,
      version: version,
      strategy: strategy,
      bindToPhysicalInterface: bindToPhysicalInterface,
    );
    if (strategy == 'general (A).bat') throw StateError('Could not start.');
  }
}

void main() {
  test('a partial improvement remains visible per service and keeps the current strategy', () async {
    final manager = MemoryZapretManager();
    final report = await ZapretStrategyTester(
      manager: manager,
      probe: _DetailedProbe(manager),
    ).testAll(version: '1.10.4', strategies: ['general (ALT9).bat']);
    expect(
      report.baselineDetails[ZapretTarget.discord]!.first.outcome,
      'Timed out',
    );
    final result = report.results.single;
    expect(result.details[ZapretTarget.youtube]!.map((row) => row.outcome), [
      'HTTP 200',
      'Certificate verification failed',
      'No reply',
    ]);
    expect(report.bestImprovement(ZapretTarget.discord), (
      strategy: result.strategy,
      gained: 1,
      lost: 0,
    ));
    expect(report.bestImprovement(ZapretTarget.youtube), (
      strategy: result.strategy,
      gained: 1,
      lost: 0,
    ));
    expect(report.recommendedStrategy, isNull);
  });
  test(
    'cancel stops after the current strategy and cleans its process',
    () async {
      final manager = MemoryZapretManager();
      var cancel = false;
      final report =
          await ZapretStrategyTester(
            manager: manager,
            probe: _CancelProbe(manager, () => cancel = true),
          ).testAll(
            version: '1.10.4',
            strategies: ['general (A).bat', 'general (B).bat'],
            shouldStop: () => cancel,
          );
      expect(report.results.length, 1);
      expect(manager.startCount, 1);
      expect(manager.stopCount, 1);
      expect(manager.activeStrategy, isNull);
    },
  );

  test('a failing strategy is stopped before the next one starts', () async {
    final manager = _FailingManager();
    final report =
        await ZapretStrategyTester(
          manager: manager,
          probe: _Probe(manager),
        ).testAll(
          version: '1.10.4',
          strategies: ['general (A).bat', 'general (B).bat'],
        );
    expect(report.results.first.error, contains('Could not start'));
    expect(report.results.last.error, isNull);
    expect(manager.startCount, 2);
    expect(manager.stopCount, 2);
    expect(manager.activeStrategy, isNull);
  });

  test(
    'all strategies are isolated and the best improvement is recommended',
    () async {
      final manager = MemoryZapretManager();
      final snapshots = <ZapretTestReport>[];
      final startsAtPublication = <int>[];
      final report =
          await ZapretStrategyTester(
            manager: manager,
            probe: _Probe(manager),
          ).testAll(
            version: '1.10.4',
            strategies: ['general (A).bat', 'general (B).bat'],
            onReport: (current) {
              snapshots.add(current);
              startsAtPublication.add(manager.startCount);
            },
          );
      expect(snapshots.map((current) => current.baseline.length), [1, 2, 2, 2]);
      expect(snapshots.map((current) => current.results.length), [0, 0, 1, 2]);
      expect(startsAtPublication, [0, 0, 1, 2]);
      expect(report.baseline[ZapretTarget.discord], isNull);
      expect(report.baseline[ZapretTarget.youtube], isNotNull);
      expect(report.results.map((result) => result.strategy), [
        'general (A).bat',
        'general (B).bat',
      ]);
      expect(report.results.last.successes, 2);
      expect(report.recommendedStrategy, 'general (B).bat');
      expect(manager.startCount, 2);
      expect(manager.stopCount, 2);
      expect(manager.activeStrategy, isNull);
      expect(manager.lastPlan!.domains, [
        'discord.com',
        'discord.gg',
        'discord.media',
        'discordapp.com',
        'discordapp.net',
        'discordcdn.com',
        'googlevideo.com',
        'youtu.be',
        'youtube-nocookie.com',
        'youtube.com',
        'ytimg.com',
      ]);
      expect(manager.lastBoundToPhysicalInterface, isTrue);
    },
  );

  test(
    'no strategy is selected when baseline already reaches both services',
    () async {
      final report = ZapretTestReport(
        baseline: {
          ZapretTarget.discord: const Duration(milliseconds: 10),
          ZapretTarget.youtube: const Duration(milliseconds: 10),
        },
        results: [
          const ZapretStrategyResult(
            strategy: 'general.bat',
            checks: {
              ZapretTarget.discord: Duration(milliseconds: 5),
              ZapretTarget.youtube: Duration(milliseconds: 5),
            },
          ),
        ],
      );
      expect(report.recommendedStrategy, isNull);
    },
  );

  test('partial improvement is reported without automatic selection', () {
    const report = ZapretTestReport(
      baseline: {ZapretTarget.discord: null, ZapretTarget.youtube: null},
      results: [
        ZapretStrategyResult(
          strategy: 'general.bat',
          checks: {
            ZapretTarget.discord: Duration(milliseconds: 20),
            ZapretTarget.youtube: null,
          },
        ),
      ],
    );
    expect(report.results.single.successes, 1);
    expect(report.recommendedStrategy, isNull);
  });
}
