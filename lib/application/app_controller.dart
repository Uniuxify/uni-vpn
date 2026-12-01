import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/policy.dart';
import '../domain/profile.dart';
import '../domain/core_diagnostic.dart';
import '../domain/subscription.dart';
import '../domain/xray_config.dart';
import '../domain/zapret_release.dart';
import '../domain/zapret_plan.dart';
import 'backend.dart';
import 'core_diagnostics.dart';
import 'repository.dart';
import 'geodata_loader.dart';
import '../domain/route_inspector.dart';
import '../domain/routing_profiles.dart';
import '../domain/standard_routing.dart';
import 'rule_data_validator.dart';
import 'subscription_client.dart';
import 'traffic_log.dart';
import 'zapret_manager.dart';
import 'zapret_strategy_test.dart';
import 'xray_installer.dart';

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
    this.verifyNetworkPrivileges,
    this.includeBuiltInRouting = false,
    this.isAndroid = false,
    this.zapretRelease = pinnedZapretRelease,
    SubscriptionClient? subscriptionClient,
    ZapretManager? zapretManager,
    XrayInstaller? xrayInstaller,
    ZapretStrategyTester? zapretStrategyTester,
    RuleDataValidator? ruleDataValidator,
    GeoDataLoader? geoDataLoader,
  }) : subscriptionClient = subscriptionClient ?? SubscriptionClient(),
       zapretManager = zapretManager ?? createZapretManager(),
       xrayInstaller = xrayInstaller ?? createXrayInstaller() {
    this.ruleDataValidator = ruleDataValidator ?? createRuleDataValidator();
    this.geoDataLoader = geoDataLoader ?? createGeoDataLoader();
    _backendSubscription = backend.unexpectedExits.listen(_onComponentExit);
    final diagnosticSource = backend;
    if (diagnosticSource is ResumableVpnBackend) {
      _externalDisconnectSubscription = diagnosticSource.externalDisconnects
          .listen((_) {
            if (status != ConnectionStatus.connected) return;
            status = ConnectionStatus.disconnected;
            notifyListeners();
          });
    }
    if (diagnosticSource is CoreDiagnosticSource) {
      _coreDiagnostics =
          (diagnosticSource as CoreDiagnosticSource).coreDiagnostics;
      _coreDiagnostics!.addListener(notifyListeners);
    }
    _zapretSubscription = this.zapretManager.unexpectedExits.listen(
      _onComponentExit,
    );
    this.zapretStrategyTester =
        zapretStrategyTester ??
        ZapretStrategyTester(
          manager: this.zapretManager,
          probe: createZapretProbe(),
        );
  }

  final AppRepository repository;
  final VpnBackend backend;
  final Future<void> Function()? verifyNetworkPrivileges;
  final bool includeBuiltInRouting;
  final bool isAndroid;
  XrayPlatform get _xrayPlatform =>
      isAndroid ? XrayPlatform.android : XrayPlatform.windows;
  CoreDiagnostics? _coreDiagnostics;
  bool get hasCoreDiagnostics => _coreDiagnostics != null;
  List<CoreDiagnostic> get coreDiagnostics =>
      _coreDiagnostics?.entries ?? const [];
  void clearCoreDiagnostics() => _coreDiagnostics?.clear();
  TrafficLog? get trafficLog => _coreDiagnostics?.trafficLog;
  final SubscriptionClient subscriptionClient;
  final ZapretManager zapretManager;
  final XrayInstaller xrayInstaller;
  late final RuleDataValidator ruleDataValidator;
  late final GeoDataLoader geoDataLoader;

  Future<({RouteInspection result, String note, RoutingPolicy policy})>
  inspectDestination({String? domain, String? ip}) async {
    final current = policy;
    final data = await geoDataLoader.load(current);
    return (
      result: inspectRoute(
        current,
        domain: domain,
        ip: ip,
        categoryMatch: data.match,
      ),
      note: data.note,
      policy: current,
    );
  }

  late final ZapretStrategyTester zapretStrategyTester;
  late final StreamSubscription<String> _backendSubscription;
  StreamSubscription<void>? _externalDisconnectSubscription;
  late final StreamSubscription<String> _zapretSubscription;
  String? _componentFailure;
  RoutingPolicy policy = const RoutingPolicy();
  RoutingProfiles? _routingProfiles;
  bool _routingLoadFailed = false;
  String get activeRoutingProfileId =>
      _routingProfiles?.activeId ?? legacyRoutingProfileId;
  List<NamedRoutingProfile> get routingProfiles =>
      _routingProfiles?.profiles ??
      [
        NamedRoutingProfile(
          id: legacyRoutingProfileId,
          name: 'Current routing',
          policy: policy,
        ),
      ];
  List<VlessProfile> profiles = [];
  String? subscriptionUrl;
  final ZapretRelease zapretRelease;
  bool get canTestZapret =>
      status == ConnectionStatus.disconnected &&
      !busy &&
      !zapretBusy &&
      zapretInstalled != null &&
      zapretStrategies.isNotEmpty;
  String? zapretInstalled;
  List<String> zapretStrategies = [];
  String? selectedZapretStrategy;
  bool zapretBusy = false;
  bool _stopZapretTest = false;
  bool get zapretTestCancelled =>
      zapretTestProgress == null && zapretTestReport != null && _stopZapretTest;
  bool get zapretTestCancelling =>
      zapretTestProgress != null && _stopZapretTest;
  ZapretTestReport? zapretTestReport;
  bool zapretTestApplied = false;
  String? zapretTestProgress;
  String? zapretTestError;
  bool xrayInstalled = false;
  GeoDataSource geoDataSource = GeoDataSource.unavailable;
  bool xrayBusy = false;
  ConnectionStatus status = ConnectionStatus.disconnected;
  String error = '';
  bool _busy = false;
  bool _stateBusy = false;
  bool _connectCancelled = false;
  bool _cleanupRequired = false;
  bool get cleanupRequired => _cleanupRequired;
  bool get busy => _busy || _stateBusy;
  set busy(bool value) => _busy = value;
  bool get canCancelConnect =>
      status == ConnectionStatus.preparing ||
      status == ConnectionStatus.connecting;
  bool get cancellingConnect => _connectCancelled;

  void cancelConnect() {
    if (!canCancelConnect) return;
    _connectCancelled = true;
    status = ConnectionStatus.disconnecting;
    final activeBackend = backend;
    if (activeBackend is CancellableVpnBackend) activeBackend.cancelStartup();
    notifyListeners();
  }

  void _checkConnectCancelled() {
    if (_connectCancelled) throw StateError('Connection cancelled.');
  }

  Future<void> _stopComponents() async {
    _cleanupRequired = true;
    (Object, StackTrace)? xrayFailure;
    try {
      await backend.disconnect();
    } catch (error, stack) {
      xrayFailure = (error, stack);
    }
    try {
      await zapretManager.stop();
    } catch (error) {
      if (xrayFailure case (final xrayError, _)) {
        throw StateError(
          'Xray cleanup failed: $xrayError\nZapret cleanup failed: $error',
        );
      }
      rethrow;
    }
    if (xrayFailure case (final error, final stack)) {
      Error.throwWithStackTrace(error, stack);
    }
    _cleanupRequired = false;
  }

  Future<void> _onComponentExit(String message) async {
    if (status == ConnectionStatus.connecting) {
      _componentFailure ??= message;
      return;
    }
    if (status != ConnectionStatus.connected) return;
    busy = true;
    status = ConnectionStatus.error;
    error = message;
    notifyListeners();
    try {
      await _stopComponents();
    } catch (cleanupError) {
      error = '$message Cleanup failed: $cleanupError';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  void _checkStartupHealth() {
    _checkConnectCancelled();
    if (_componentFailure case final failure?) {
      throw StateError(failure);
    }
  }

  @override
  void dispose() {
    _coreDiagnostics?.removeListener(notifyListeners);
    _backendSubscription.cancel();
    _externalDisconnectSubscription?.cancel();
    final session = backend;
    if (session is ResumableVpnBackend) {
      session.detach();
    }
    _zapretSubscription.cancel();
    super.dispose();
  }

  Future<void> initialize() async {
    _routingLoadFailed = true;
    await backend.prepare();
    _routingProfiles = await repository.loadRoutingProfiles();
    final legacy = _routingProfiles == null
        ? await repository.loadLegacyPolicy()
        : null;
    profiles = await repository.loadProfiles();
    if (includeBuiltInRouting) {
      final catalog = withBuiltInRouting(
        existing: _routingProfiles,
        legacy: legacy,
        proxyId: profiles.lastOrNull?.id,
      );
      if (!identical(catalog, _routingProfiles)) {
        await _storeRoutingProfiles(catalog);
      }
    }
    policy = _routingProfiles?.active.policy ?? legacy ?? const RoutingPolicy();
    _routingLoadFailed = false;
    subscriptionUrl = await repository.loadSubscriptionUrl();
    if (isAndroid) {
      final session = backend;
      if (session is ResumableVpnBackend) {
        switch (await session.restoreSession()) {
          case VpnSessionState.connected:
            trafficLog?.setProxyProfiles(profiles);
            status = ConnectionStatus.connected;
          case VpnSessionState.cleanupRequired:
            status = ConnectionStatus.error;
            _cleanupRequired = true;
            error = 'Android VPN cleanup is incomplete. Retry Disconnect.';
          case VpnSessionState.disconnected:
            break;
        }
      }
      notifyListeners();
      return;
    }
    xrayInstalled = await xrayInstaller.isInstalled();
    geoDataSource = await geoDataLoader.source(pinnedInstalled: xrayInstalled);
    zapretStrategies = await zapretManager.strategies(zapretRelease.version);
    zapretInstalled = zapretStrategies.isEmpty ? null : zapretRelease.version;
    final savedStrategy = await repository.loadZapretStrategy();
    selectedZapretStrategy = savedStrategy == null
        ? zapretStrategies.firstOrNull
        : zapretStrategies.contains(savedStrategy)
        ? savedStrategy
        : null;
    notifyListeners();
  }

  Future<void> installXray() async {
    if (xrayBusy || busy || status == ConnectionStatus.connected) {
      throw StateError('Disconnect before installing Xray.');
    }
    xrayBusy = true;
    busy = true;
    notifyListeners();
    try {
      await xrayInstaller.install();
      xrayInstalled = await xrayInstaller.isInstalled();
      if (!xrayInstalled) {
        throw StateError('Xray installation was not found after download.');
      }
      geoDataSource = await geoDataLoader.source(
        pinnedInstalled: xrayInstalled,
      );
    } finally {
      xrayBusy = false;
      busy = false;
      notifyListeners();
    }
  }

  Future<void> installZapret() async {
    if (busy || zapretBusy || status == ConnectionStatus.connected) {
      throw StateError('Disconnect before changing Zapret.');
    }
    busy = true;
    zapretBusy = true;
    notifyListeners();
    try {
      final release = zapretRelease;
      final savedStrategy = await repository.loadZapretStrategy();
      final preferred = selectedZapretStrategy ?? savedStrategy;
      if (preferred != null && savedStrategy == null) {
        await repository.saveZapretStrategy(preferred);
      }
      await zapretManager.install(release);
      final strategies = await zapretManager.strategies(release.version);
      if (strategies.isEmpty) {
        throw StateError('Zapret installation was not found after download.');
      }
      zapretInstalled = release.version;
      zapretStrategies = strategies;
      _clearZapretTestResult();
      selectedZapretStrategy = preferred == null
          ? strategies.first
          : strategies.contains(preferred)
          ? preferred
          : null;
    } finally {
      zapretBusy = false;
      busy = false;
      notifyListeners();
    }
  }

  Future<void> selectZapretStrategy(String strategy) async {
    await _changeSavedState(() async {
      if (status == ConnectionStatus.connected) {
        throw StateError('Disconnect before changing Zapret strategy.');
      }
      if (!zapretStrategies.contains(strategy)) {
        throw const FormatException('Select an installed Zapret strategy.');
      }
      await repository.saveZapretStrategy(strategy);
      selectedZapretStrategy = strategy;
    });
  }

  Future<void> testZapretStrategies() async {
    if (status != ConnectionStatus.disconnected || busy || zapretBusy) {
      throw StateError('Disconnect before testing Zapret strategies.');
    }
    final version = zapretInstalled;
    if (version == null || zapretStrategies.isEmpty) {
      throw StateError('Install Zapret before testing its strategies.');
    }
    busy = true;
    zapretBusy = true;
    _stopZapretTest = false;
    _clearZapretTestResult();
    zapretTestProgress = 'Preparing tests';
    notifyListeners();
    try {
      await verifyNetworkPrivileges?.call();
      final report = await zapretStrategyTester.testAll(
        version: version,
        strategies: zapretStrategies,
        shouldStop: () => _stopZapretTest,
        onReport: (report) {
          zapretTestReport = report;
          notifyListeners();
        },
        onProgress: (message) {
          zapretTestProgress = message;
          notifyListeners();
        },
      );
      zapretTestReport = report;
      final recommended = report.recommendedStrategy;
      if (recommended != null && !_stopZapretTest) {
        await repository.saveZapretStrategy(recommended);
        selectedZapretStrategy = recommended;
        zapretTestApplied = true;
      }
    } on ZapretTestCleanupFailure catch (failure) {
      _cleanupRequired = true;
      status = ConnectionStatus.error;
      error = failure.message;
      zapretTestError = failure.message;
      rethrow;
    } on StateError catch (failure) {
      zapretTestError = failure.message;
      rethrow;
    } finally {
      zapretTestProgress = null;
      zapretBusy = false;
      busy = false;
      notifyListeners();
    }
  }

  void _clearZapretTestResult() {
    zapretTestReport = null;
    zapretTestApplied = false;
    zapretTestError = null;
  }

  void stopZapretTests() {
    if (zapretTestProgress == null || _stopZapretTest) return;
    _stopZapretTest = true;
    notifyListeners();
  }

  Future<int> importSubscription(String url) async {
    if (status == ConnectionStatus.connected || busy) {
      throw StateError('Disconnect before changing profiles.');
    }
    return _changeSavedState(() async {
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
      await repository.saveSubscriptionState(next, url);
      profiles = next;
      subscriptionUrl = url;
      notifyListeners();
      return fetched.length;
    });
  }

  Future<int> refreshSubscription() async {
    final url = subscriptionUrl;
    if (url == null) throw StateError('No subscription has been saved.');
    return importSubscription(url);
  }

  Future<void> importProfile(String uri) async {
    if (status == ConnectionStatus.connected || busy) {
      throw StateError('Disconnect before changing profiles.');
    }
    await _changeSavedState(() async {
      final profile = parseVlessUri(uri);
      final copy = List<VlessProfile>.of(profiles);
      final existing = copy.indexWhere(
        (item) =>
            item.address == profile.address &&
            item.port == profile.port &&
            item.userId == profile.userId,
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
    });
  }

  Future<void> saveManualProfile({
    String? id,
    required String name,
    required String address,
    required int port,
    required String userId,
    required String serverName,
    required String publicKey,
    required String shortId,
    required String fingerprint,
    required String flow,
    required String spiderX,
  }) async {
    if (status == ConnectionStatus.connected || busy) {
      throw StateError('Disconnect before changing profiles.');
    }
    await _changeSavedState(() async {
      final existing = id == null
          ? -1
          : profiles.indexWhere((profile) => profile.id == id);
      if (id != null && existing < 0) {
        throw const FormatException('Profile was not found.');
      }
      final validated = createManualVlessProfile(
        id: id,
        name: name,
        address: address,
        port: port,
        userId: userId,
        serverName: serverName,
        publicKey: publicKey,
        shortId: shortId,
        fingerprint: fingerprint,
        flow: flow,
        spiderX: spiderX,
      );
      final next = [...profiles];
      if (existing < 0) {
        next.add(validated);
      } else {
        next[existing] = validated;
      }
      await repository.saveProfiles(next);
      profiles = next;
      notifyListeners();
    });
  }

  Future<void> deleteProfile(String id) async {
    if (status == ConnectionStatus.connected || busy) {
      throw StateError('Disconnect before changing profiles.');
    }
    await _changeSavedState(() async {
      _requireLoadedRouting();
      if (routingProfiles.any((profile) {
        final rules = profile.policy;
        return rules.defaultProfileId == id ||
            rules.zapretNodes.any((node) => node.profileId == id) ||
            rules.paths.any((path) => analyzePath(path).exit.profileId == id);
      })) {
        throw StateError(
          'This profile is used by a routing path or Other. Change its routing profile before deleting it.',
        );
      }
      if (!profiles.any((profile) => profile.id == id)) {
        throw const FormatException('Profile was not found.');
      }
      final next = profiles.where((profile) => profile.id != id).toList();
      await repository.saveProfiles(next);
      profiles = next;
      notifyListeners();
    });
  }

  Future<void> savePolicy(RoutingPolicy next) async {
    await _changeSavedState(() => _savePolicy(next));
  }

  Future<void> validateRoutingCategory(Condition condition) =>
      ruleDataValidator.validate(
        RoutingPolicy(
          paths: [
            createPath(
              existingId: 'category-preview',
              name: 'Category preview',
              conditions: [condition],
              exit: ExitKind.direct,
              priority: 0,
            ),
          ],
        ),
      );

  Future<void> createRoutingProfile(String name) =>
      _changeRoutingProfiles((profiles) => profiles.add(name));

  bool get activeRoutingProfileIsBuiltIn =>
      builtInRoutingNames.containsKey(activeRoutingProfileId);

  Future<void> resetRoutingProfile(String id) =>
      _changeRoutingProfiles((catalog) {
        if (catalog.activeId != id) {
          throw StateError('The selected routing profile changed.');
        }
        final priorProxy = catalog.active.policy.defaultProfileId;
        final proxyId = profiles.any((profile) => profile.id == priorProxy)
            ? priorProxy
            : profiles.lastOrNull?.id;
        return catalog.replaceActive(builtInRoutingPolicy(id, proxyId: proxyId));
      });

  Future<void> selectRoutingProfile(String id) async {
    if (id == activeRoutingProfileId) return;
    await _changeRoutingProfiles((profiles) => profiles.select(id));
  }

  Future<void> _changeRoutingProfiles(
    RoutingProfiles Function(RoutingProfiles) change,
  ) async {
    if (status == ConnectionStatus.connected) {
      throw StateError('Disconnect before switching routing profiles.');
    }
    await _changeSavedState(() async {
      _requireLoadedRouting();
      final current =
          _routingProfiles ??
          RoutingProfiles(
            activeId: activeRoutingProfileId,
            profiles: routingProfiles,
          );
      await _storeRoutingProfiles(change(current));
    });
  }

  Future<void> _storeRoutingProfiles(RoutingProfiles next) async {
    await repository.saveRoutingProfiles(next);
    _routingProfiles = next;
    policy = next.active.policy;
  }

  Future<void> _storePolicy(RoutingPolicy next) async {
    _requireLoadedRouting();
    final profiles = _routingProfiles;
    if (profiles != null) {
      await _storeRoutingProfiles(profiles.replaceActive(next));
    } else {
      await repository.savePolicy(next);
      policy = next;
    }
  }

  void _requireLoadedRouting() {
    if (_routingLoadFailed) {
      throw StateError(
        'Saved routing could not be loaded. Check the routing files and restart the app.',
      );
    }
  }

  Future<T> _changeSavedState<T>(Future<T> Function() operation) async {
    if (busy) throw StateError('Wait for the current operation to finish.');
    _stateBusy = true;
    notifyListeners();
    try {
      return await operation();
    } finally {
      _stateBusy = false;
      notifyListeners();
    }
  }

  Future<void> _savePolicy(RoutingPolicy next) async {
    if (status == ConnectionStatus.connected) {
      throw StateError('Disconnect before changing the active policy.');
    }
    validatePolicy(next);
    ZapretPlan.fromPolicy(next, profiles: profiles);
    // An unassigned Other exit can be edited, but Connect still requires a proxy.
    final isDraft =
        next.defaultExit == ExitKind.vless && next.defaultProfileId == null;
    compileXrayConfig(
      isDraft ? next.withDefaultExit(ExitKind.block) : next,
      profiles,
      platform: _xrayPlatform,
    );
    await ruleDataValidator.validate(next);
    await _storePolicy(next);
    notifyListeners();
  }

  Future<void> moveCanvasNode(String id, NodePosition position) async {
    await _changeSavedState(() async {
      final next = policy.withNodePosition(id, position);
      await _storePolicy(next);
    });
  }

  Future<void> reconnectCanvasPath(
    String pathId,
    ExitKind exit,
    String? profileId,
  ) async {
    if (busy) throw StateError('Wait for the current operation to finish.');
    if (pathId == otherRoutingNodeId) {
      await savePolicy(policy.withDefaultExit(exit, profileId: profileId));
      return;
    }
    if (pathId.startsWith('processor:')) {
      final id = pathId.substring('processor:'.length);
      final node = _zapretNode(id);
      await saveZapretNode(
        name: node.name,
        exit: exit,
        profileId: profileId,
        id: id,
      );
      return;
    }
    final path = policy.paths.firstWhere(
      (item) => item.id == pathId,
      orElse: () => throw const FormatException('Unknown routing path.'),
    );
    if (analyzePath(path).processor != null) {
      await savePolicy(
        policy.copyWith(
          paths: [
            for (final item in policy.paths)
              if (item.id == pathId)
                routeToExit(item, exit, profileId)
              else
                item,
          ],
        ),
      );
      return;
    }
    await savePolicy(reconnectPath(policy, pathId, exit, profileId: profileId));
  }

  ZapretNode _zapretNode(String id) => policy.availableZapretNodes.firstWhere(
    (node) => node.id == id,
    orElse: () => throw const FormatException('Unknown Zapret node.'),
  );

  void _requireZapretInstalled() {
    if (zapretInstalled == null) {
      throw StateError(
        'Install Zapret in Settings before editing Zapret nodes.',
      );
    }
  }

  Future<void> saveZapretNode({
    String? id,
    required String name,
    required ExitKind exit,
    String? profileId,
  }) async {
    _requireZapretInstalled();
    if (exit == ExitKind.vless &&
        !profiles.any((profile) => profile.id == profileId)) {
      throw const FormatException(
        'Choose a proxy profile for the Zapret node.',
      );
    }
    final node = ZapretNode(
      id: id ?? 'zapret-${DateTime.now().microsecondsSinceEpoch}',
      name: name.trim(),
      exit: exit,
      profileId: exit == ExitKind.vless ? profileId : null,
    );
    await savePolicy(setZapretNode(policy, node));
  }

  Future<void> connectCanvasPathToZapret(String pathId, String zapretId) async {
    _requireZapretInstalled();
    if (!policy.paths.any((path) => path.id == pathId)) {
      throw const FormatException(
        'Connect a destination path to the Zapret node.',
      );
    }
    final node = _zapretNode(zapretId);
    await savePolicy(
      policy.copyWith(
        paths: [
          for (final path in policy.paths)
            if (path.id == pathId) routeThroughZapret(path, node) else path,
        ],
      ),
    );
  }

  Future<void> connect() async {
    if (busy || _cleanupRequired || status == ConnectionStatus.connected) {
      return;
    }
    busy = true;
    status = ConnectionStatus.preparing;
    error = '';
    _componentFailure = null;
    var attemptedStartup = false;
    notifyListeners();
    try {
      _requireLoadedRouting();
      final configuration = compileXrayConfig(
        policy,
        profiles,
        platform: _xrayPlatform,
      );
      final zapretPlan = ZapretPlan.fromPolicy(policy, profiles: profiles);
      final version = zapretInstalled;
      final strategy = selectedZapretStrategy;
      if (zapretPlan != null && (version == null || strategy == null)) {
        throw StateError(
          'Install Zapret and select a strategy before connecting.',
        );
      }
      await verifyNetworkPrivileges?.call();
      _checkConnectCancelled();
      trafficLog?.setProxyProfiles(profiles);
      attemptedStartup = true;
      await backend.connect(
        configuration,
        beforeNetworking: () async {
          _checkConnectCancelled();
          status = ConnectionStatus.connecting;
          notifyListeners();
          _checkConnectCancelled();
          if (zapretPlan != null) {
            await zapretManager.start(
              zapretPlan,
              version: version!,
              strategy: strategy!,
              bindToPhysicalInterface: true,
            );
          }
          _checkStartupHealth();
        },
      );
      _checkStartupHealth();
      status = ConnectionStatus.connected;
    } catch (exception) {
      final cancelled = _connectCancelled;
      final message = exception is FormatException
          ? exception.message
          : exception.toString().replaceFirst('Bad state: ', '');
      try {
        if (attemptedStartup) {
          status = ConnectionStatus.disconnecting;
          notifyListeners();
          await _stopComponents();
        }
        status = cancelled
            ? ConnectionStatus.disconnected
            : ConnectionStatus.error;
        if (!cancelled) error = message;
      } catch (cleanupError) {
        status = ConnectionStatus.error;
        error = cancelled
            ? 'Connection cancellation cleanup failed: $cleanupError'
            : '$message Cleanup failed: $cleanupError';
      }
    } finally {
      _connectCancelled = false;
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
      await _stopComponents();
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
