import 'routing_canvas.dart';
import 'traffic_log_screen.dart';

import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:material_ui/material_ui.dart';

import '../application/app_controller.dart';
import '../application/xray_installer.dart';
import '../application/zapret_strategy_test.dart';
import '../domain/policy.dart';
import '../domain/profile.dart';
import '../domain/route_inspector.dart';
import '../domain/service_groups.dart';

const _background = Color(0xFF080807);
const _surface = Color(0xFF1C1812);
const _border = Color(0xFF654723);
const _amber = Color(0xFFFFBF5D);
const _muted = Color(0xFFB5A58F);

String _conditionLabel(ConditionKind kind) => switch (kind) {
  ConditionKind.domain => 'Exact domain',
  ConditionKind.domainSuffix => 'Domain suffix',
  ConditionKind.ip => 'IP address',
  ConditionKind.cidr => 'CIDR range',
  ConditionKind.geosite => 'Geosite',
  ConditionKind.geoip => 'GeoIP',
  ConditionKind.serviceGroup => 'Service group',
  ConditionKind.protocol => 'Protocol',
  ConditionKind.process => 'Process name',
};

class UniVpnApp extends StatelessWidget {
  const UniVpnApp({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Uni VPN',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: _background,
      colorScheme: const ColorScheme.dark(
        primary: _amber,
        surface: _surface,
        onSurface: Colors.white,
      ),
      inputDecorationTheme: InputDecorationTheme(
        hintStyle: const TextStyle(color: Color(0xFF9E9E9E)),
        filled: true,
        fillColor: const Color(0xFF11100D),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _border),
        ),
      ),
    ),
    home: AppShell(controller: controller),
  );
}

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.controller});
  final AppController controller;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int page = 0;
  late final AppLifecycleListener lifecycle;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onExitRequested: _requestExit);
  }

  Future<AppExitResponse> _requestExit() async {
    final controller = widget.controller;
    if (controller.canCancelConnect ||
        controller.status == ConnectionStatus.disconnecting) {
      final finished = Completer<void>();
      void checkFinished() {
        if (!controller.busy && !finished.isCompleted) finished.complete();
      }

      controller.addListener(checkFinished);
      try {
        controller.cancelConnect();
        checkFinished();
        await finished.future;
      } finally {
        controller.removeListener(checkFinished);
      }
    } else {
      if (controller.busy) return AppExitResponse.cancel;
      await controller.disconnect();
    }
    return controller.status == ConnectionStatus.disconnected
        ? AppExitResponse.exit
        : AppExitResponse.cancel;
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) => Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const _Header(),
            Expanded(
              child: IndexedStack(
                index: page,
                children: [
                  _HomeScreen(
                    controller: widget.controller,
                    onNavigate: (index) => setState(() => page = index),
                  ),
                  _GraphScreen(controller: widget.controller),
                  _SettingsScreen(controller: widget.controller),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: NavigationBar(
          height: 70,
          backgroundColor: const Color(0xFF15110C),
          indicatorColor: const Color(0xFF674011),
          selectedIndex: page,
          onDestinationSelected: (index) => setState(() => page = index),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: 'Home',
            ),
            NavigationDestination(
              icon: Icon(Icons.account_tree_outlined),
              selectedIcon: Icon(Icons.account_tree),
              label: 'Routing',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings),
              label: 'Settings',
            ),
          ],
        ),
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header();
  @override
  Widget build(BuildContext context) => Container(
    height: 58,
    padding: const EdgeInsets.symmetric(horizontal: 20),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: _border)),
    ),
    child: const Row(
      children: [
        Icon(Icons.shield_outlined, color: _amber),
        SizedBox(width: 9),
        Expanded(
          child: Text(
            'Uni VPN',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
        ),
      ],
    ),
  );
}

class _HomeScreen extends StatelessWidget {
  const _HomeScreen({required this.controller, required this.onNavigate});
  final AppController controller;
  final ValueChanged<int> onNavigate;

  @override
  Widget build(BuildContext context) {
    final connected = controller.status == ConnectionStatus.connected;
    final canCancel = controller.canCancelConnect;
    final testingZapret = controller.zapretTestProgress != null;
    final canCancelZapret = testingZapret && !controller.zapretTestCancelling;
    final retryCleanup =
        controller.status == ConnectionStatus.error &&
        controller.cleanupRequired;
    final action = testingZapret
        ? canCancelZapret
              ? 'Press to cancel'
              : 'Cancelling…'
        : canCancel
        ? 'Cancel'
        : controller.cancellingConnect
        ? 'Cancelling…'
        : controller.status == ConnectionStatus.disconnecting
        ? 'Disconnecting…'
        : retryCleanup
        ? 'Retry cleanup'
        : connected
        ? 'Disconnect'
        : 'Connect';
    final label = testingZapret
        ? 'Testing Zapret strategies'
        : switch (controller.status) {
            ConnectionStatus.disconnected => 'Disconnected',
            ConnectionStatus.preparing => 'Preparing',
            ConnectionStatus.connecting => 'Connecting',
            ConnectionStatus.connected => 'Connected',
            ConnectionStatus.disconnecting =>
              controller.cancellingConnect
                  ? 'Cancelling connection'
                  : 'Disconnecting',
            ConnectionStatus.error => 'Connection error',
          };
    final VoidCallback? onAction = controller.androidPreview
        ? null
        : testingZapret
        ? canCancelZapret
              ? controller.stopZapretTests
              : null
        : canCancel
        ? controller.cancelConnect
        : controller.busy
        ? null
        : () => connected || retryCleanup
              ? controller.disconnect()
              : controller.connect();
    return LayoutBuilder(
      builder: (context, constraints) {
        final gap = ((constraints.maxHeight - 570) / 2).clamp(24.0, 90.0);
        return SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 25, 20, 18),
            child: Column(
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 31,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (controller.androidPreview)
                  const Text(
                    'The Android VPN tunnel is not available yet.',
                    textAlign: TextAlign.center,
                  ),
                if (controller.error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 13),
                    child: Text(
                      controller.error,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFFFF9D82),
                        fontSize: 12,
                      ),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.symmetric(vertical: gap),
                  child: Center(
                    child: Semantics(
                      label: testingZapret
                          ? canCancelZapret
                                ? 'Cancel Zapret strategy tests'
                                : 'Cancelling Zapret strategy tests'
                          : '$action VPN',
                      button: true,
                      enabled: onAction != null,
                      child: InkWell(
                        key: const Key('connectionButton'),
                        customBorder: const CircleBorder(),
                        focusColor: const Color(0x55FFBF5D),
                        onTap: onAction,
                        child: ExcludeSemantics(
                          child: Ink(
                            width: 216,
                            height: 216,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF21180E),
                              border: Border.all(color: _amber, width: 3),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x443F2507),
                                  blurRadius: 35,
                                  spreadRadius: 7,
                                ),
                              ],
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Flexible(
                                  child: controller.busy
                                      ? const SizedBox(
                                          width: 96,
                                          height: 96,
                                          child: Center(
                                            child: CircularProgressIndicator(),
                                          ),
                                        )
                                      : Image.asset(
                                          connected
                                              ? 'assets/images/connect-on.png'
                                              : 'assets/images/connect-off.png',
                                          width: 130,
                                          height: 130,
                                          fit: BoxFit.contain,
                                          errorBuilder: (_, _, _) => const Icon(
                                            Icons.power_settings_new,
                                            size: 90,
                                            color: _amber,
                                          ),
                                        ),
                                ),
                                const SizedBox(height: 4),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      action,
                                      style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.bold,
                                        color: _amber,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                _InfoCard(
                  icon: Icons.dns_outlined,
                  title: 'Proxy profile',
                  detail: controller.profiles.isEmpty
                      ? 'Add a VLESS + REALITY profile'
                      : controller.profiles.first.name,
                  onTap: () => onNavigate(2),
                ),
                const SizedBox(height: 9),
                _InfoCard(
                  icon: Icons.account_tree_outlined,
                  title: 'Routing',
                  detail:
                      '${controller.policy.paths.where((path) => path.enabled).length} active paths',
                  onTap: () => onNavigate(1),
                ),
                if (!controller.androidPreview) ...[
                  const SizedBox(height: 9),
                  _InfoCard(
                    icon: Icons.bolt_outlined,
                    title: 'Zapret',
                    detail: controller.zapretInstalled == null
                        ? 'Not installed'
                        : '${controller.zapretInstalled} · ${controller.selectedZapretStrategy ?? 'Select a strategy'}',
                    onTap: () => onNavigate(2),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.icon,
    required this.title,
    required this.detail,
    this.onTap,
  });
  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Card(
    color: _surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(15),
      side: const BorderSide(color: _border),
    ),
    margin: EdgeInsets.zero,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(15),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(icon, color: _amber, size: 25),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    detail,
                    style: const TextStyle(color: _muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            if (onTap != null) const Icon(Icons.chevron_right, color: _muted),
          ],
        ),
      ),
    ),
  );
}

class _GraphScreen extends StatelessWidget {
  const _GraphScreen({required this.controller});
  final AppController controller;
  bool get _connected => controller.status == ConnectionStatus.connected;
  bool get _canEditPolicy => !controller.busy && !_connected;

  Future<void> _expand(BuildContext context) => Navigator.of(context)
      .push<void>(
        MaterialPageRoute(
          builder: (context) => Scaffold(
            appBar: AppBar(
              title: AnimatedBuilder(
                animation: controller,
                builder: (context, _) => Text(
                  _connected ? 'Routing · Disconnect to edit' : 'Routing',
                ),
              ),
            ),
            body: SafeArea(
              child: AnimatedBuilder(
                animation: controller,
                builder: (context, _) => LayoutBuilder(
                  builder: (context, constraints) => RoutingCanvas(
                    key: ValueKey(controller.activeRoutingProfileId),
                    policy: controller.policy,
                    profiles: controller.profiles,
                    editable: _canEditPolicy,
                    canvasHeight: (constraints.maxHeight - 48).clamp(100, 2000),
                    onMove: controller.moveCanvasNode,
                    onReconnect: controller.reconnectCanvasPath,
                    onEdit: (path) => _edit(context, path),
                    onEditOther: () => _editOther(context),
                    onEditZapret: (node) => _editZapret(context, node),
                    onConnectZapret: controller.connectCanvasPathToZapret,
                    showZapret: controller.zapretInstalled != null,
                    sourceLabel: controller.androidPreview ? 'Phone' : 'PC',
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Future<void> _edit(BuildContext context, [RoutePath? path]) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: _surface,
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (context) => _PathEditor(
        controller: controller,
        existing: path,
        onDelete: path == null ? null : (context) => _delete(context, path),
      ),
    );
  }

  Future<void> _editZapret(BuildContext context, [ZapretNode? node]) =>
      showDialog<void>(
        context: context,
        builder: (_) => _ZapretNodeEditor(controller: controller, node: node),
      );

  Future<void> _selectProfile(BuildContext context, String id) async {
    try {
      await controller.selectRoutingProfile(id);
    } catch (error) {
      if (context.mounted) _showError(context, error);
    }
  }

  Future<void> _resetProfile(BuildContext context) async {
    final profile = controller.routingProfiles.firstWhere(
      (profile) => profile.id == controller.activeRoutingProfileId,
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Reset ${profile.name}?'),
        content: const Text(
          'Restore the built-in rules and node positions for this profile?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset profile'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await controller.resetRoutingProfile(profile.id);
    } catch (error) {
      if (context.mounted) _showError(context, error);
    }
  }

  Future<void> _move(
    BuildContext context,
    RoutePath path,
    int direction,
  ) async {
    try {
      await controller.savePolicy(
        movePath(controller.policy, path.id, direction),
      );
    } catch (error) {
      if (context.mounted) _showError(context, error);
    }
  }

  Future<bool> _delete(BuildContext context, RoutePath path) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete path?'),
        content: Text('Remove "${path.name}" from the routing policy?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return false;
    await controller.savePolicy(
      controller.policy.copyWith(
        paths: controller.policy.paths
            .where((item) => item.id != path.id)
            .toList(),
      ),
    );
    return true;
  }

  Future<void> _deleteFromList(BuildContext context, RoutePath path) async {
    try {
      await _delete(context, path);
    } catch (error) {
      if (context.mounted) _showError(context, error);
    }
  }

  Future<void> _editOther(BuildContext context) async {
    var exit = controller.policy.defaultExit;
    String? profileId =
        controller.policy.defaultProfileId ??
        (exit == ExitKind.vless ? controller.profiles.lastOrNull?.id : null);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Other'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Traffic that matches no enabled path uses this exit.',
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<ExitKind>(
                initialValue: exit,
                decoration: const InputDecoration(labelText: 'Exit'),
                items: const [
                  DropdownMenuItem(
                    value: ExitKind.direct,
                    child: Text('Direct'),
                  ),
                  DropdownMenuItem(value: ExitKind.block, child: Text('Block')),
                  DropdownMenuItem(
                    value: ExitKind.vless,
                    child: Text('VLESS proxy'),
                  ),
                ],
                onChanged: (value) => setDialogState(() {
                  exit = value!;
                  if (exit == ExitKind.vless) {
                    profileId ??= controller.profiles.lastOrNull?.id;
                  }
                }),
              ),
              if (exit == ExitKind.vless) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue:
                      controller.profiles.any(
                        (profile) => profile.id == profileId,
                      )
                      ? profileId
                      : null,
                  decoration: const InputDecoration(labelText: 'Proxy profile'),
                  items: [
                    for (final profile in controller.profiles)
                      DropdownMenuItem(
                        value: profile.id,
                        child: Text(profile.name),
                      ),
                  ],
                  onChanged: (value) => setDialogState(() => profileId = value),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: exit == ExitKind.vless && profileId == null
                  ? null
                  : () async {
                      try {
                        await controller.reconnectCanvasPath(
                          otherRoutingNodeId,
                          exit,
                          profileId,
                        );
                        if (dialogContext.mounted) Navigator.pop(dialogContext);
                      } catch (error) {
                        if (dialogContext.mounted) {
                          _showError(dialogContext, error);
                        }
                      }
                    },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final paths = [...controller.policy.paths]
      ..sort((a, b) => a.priority.compareTo(b.priority));
    final conflicts = pathConflicts(controller.policy);
    final canEdit = _canEditPolicy;
    final zapretNodes = controller.zapretInstalled == null
        ? const <ZapretNode>[]
        : controller.policy.availableZapretNodes;
    final proxyNames = {
      for (final profile in controller.profiles) profile.id: profile.name,
    };
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        const Text(
          'Routing',
          style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold),
        ),
        Row(
          children: [
            Expanded(
              child: Semantics(
                label: 'Routing profile',
                child: DropdownButton<String>(
                  value: controller.activeRoutingProfileId,
                  isExpanded: true,
                  items: [
                    for (final profile in controller.routingProfiles)
                      DropdownMenuItem(
                        value: profile.id,
                        child: Text(
                          profile.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: canEdit
                      ? (id) {
                          if (id != null) _selectProfile(context, id);
                        }
                      : null,
                ),
              ),
            ),
            if (controller.activeRoutingProfileIsBuiltIn)
              IconButton(
                tooltip: 'Reset profile',
                icon: const Icon(Icons.restore),
                onPressed: canEdit ? () => _resetProfile(context) : null,
              ),
            IconButton(
              tooltip: 'Add routing profile',
              icon: const Icon(Icons.add),
              onPressed: canEdit
                  ? () => showDialog<void>(
                      context: context,
                      builder: (_) =>
                          _RoutingProfileEditor(controller: controller),
                    )
                  : null,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          _connected
              ? 'Disconnect to edit routes. You can still rearrange nodes.'
              : 'The first path with any matching condition wins.',
          style: const TextStyle(color: _muted, fontSize: 13),
        ),
        const SizedBox(height: 18),
        RoutingCanvas(
          key: ValueKey(controller.activeRoutingProfileId),
          policy: controller.policy,
          profiles: controller.profiles,
          editable: canEdit,
          onMove: controller.moveCanvasNode,
          onReconnect: controller.reconnectCanvasPath,
          onEdit: (path) => _edit(context, path),
          onEditOther: () => _editOther(context),
          onEditZapret: (node) => _editZapret(context, node),
          onConnectZapret: controller.connectCanvasPathToZapret,
          showZapret: controller.zapretInstalled != null,
          sourceLabel: controller.androidPreview ? 'Phone' : 'PC',
          onExpand: () => _expand(context),
        ),
        const SizedBox(height: 14),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          runSpacing: 4,
          children: [
            FilledButton.icon(
              onPressed: canEdit ? () => _edit(context) : null,
              icon: const Icon(Icons.add),
              label: const Text('Add path'),
            ),
            TextButton(
              onPressed: canEdit ? () => _editOther(context) : null,
              child: Text(
                'Default: ${controller.policy.defaultExit == ExitKind.vless ? 'proxy' : controller.policy.defaultExit.name}',
              ),
            ),
            if (controller.zapretInstalled != null)
              TextButton.icon(
                onPressed: canEdit ? () => _editZapret(context) : null,
                icon: const Icon(Icons.add),
                label: const Text('Add Zapret node'),
              ),
          ],
        ),
        if (controller.zapretInstalled == null &&
            paths.any(
              (path) => path.enabled && analyzePath(path).processor != null,
            ))
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Install Zapret in Settings to enable the configured Zapret routes.',
              style: TextStyle(color: _muted),
            ),
          ),
        if (controller.policy.defaultExit == ExitKind.vless &&
            controller.policy.defaultProfileId == null)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Choose a proxy profile for Other before connecting.',
              style: TextStyle(color: _muted),
            ),
          ),
        if (zapretNodes.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text(
            'Zapret nodes',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          for (final node in zapretNodes)
            Card(
              color: _surface,
              child: ListTile(
                title: Text(node.name),
                subtitle: Text(
                  node.exit == ExitKind.direct
                      ? 'Direct'
                      : 'Proxy: ${proxyNames[node.profileId] ?? 'Profile required'}',
                ),
                onTap: canEdit ? () => _editZapret(context, node) : null,
              ),
            ),
        ],
        const SizedBox(height: 16),
        const Text(
          'Paths',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
        for (final path in paths)
          Card(
            color: _surface,
            child: ListTile(
              title: Text(path.name),
              subtitle: Text(
                [
                  '${analyzePath(path).processor == null ? '' : 'Zapret → '}${analyzePath(path).exit.exit!.name}',
                  if (conflicts[path.id] case final conflict?)
                    conflict.shadowed
                        ? 'Shadowed by ${conflict.earlier.name}: this path cannot win.'
                        : 'Overlaps ${conflict.earlier.name}, which comes first.',
                ].join('\n'),
              ),
              onTap: canEdit ? () => _edit(context, path) : null,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(
                    value: path.enabled,
                    onChanged: !canEdit
                        ? null
                        : (_) async {
                            try {
                              await controller.savePolicy(
                                controller.policy.copyWith(
                                  paths: [
                                    for (final item in controller.policy.paths)
                                      item.id == path.id
                                          ? item.copyWith(
                                              enabled: !item.enabled,
                                            )
                                          : item,
                                  ],
                                ),
                              );
                            } catch (error) {
                              if (context.mounted) _showError(context, error);
                            }
                          },
                  ),
                  PopupMenuButton<String>(
                    enabled: canEdit,
                    tooltip: 'Actions for ${path.name}',
                    onSelected: (action) {
                      if (action == 'up') _move(context, path, -1);
                      if (action == 'down') _move(context, path, 1);
                      if (action == 'delete') _deleteFromList(context, path);
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'up',
                        enabled: path.id != paths.first.id,
                        child: const Text('Move up'),
                      ),
                      PopupMenuItem(
                        value: 'down',
                        enabled: path.id != paths.last.id,
                        child: const Text('Move down'),
                      ),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete path'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 16),
        _RouteInspector(controller: controller),
      ],
    );
  }
}

class _RoutingProfileEditor extends StatefulWidget {
  const _RoutingProfileEditor({required this.controller});
  final AppController controller;

  @override
  State<_RoutingProfileEditor> createState() => _RoutingProfileEditorState();
}

class _RoutingProfileEditorState extends State<_RoutingProfileEditor> {
  final name = TextEditingController();
  bool saving = false;
  String? error;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving || name.text.trim().isEmpty) return;
    setState(() => saving = true);
    try {
      await widget.controller.createRoutingProfile(name.text);
      if (mounted) Navigator.pop(context);
    } catch (failure) {
      if (mounted) {
        setState(() {
          error = failure is FormatException ? failure.message : '$failure';
        });
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add routing profile'),
    content: TextField(
      autofocus: true,
      controller: name,
      enabled: !saving,
      maxLength: 60,
      decoration: InputDecoration(
        labelText: 'Routing profile name',
        errorText: error,
        errorMaxLines: 3,
      ),
      onChanged: (_) => setState(() => error = null),
      onSubmitted: (_) => save(),
    ),
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: saving || name.text.trim().isEmpty ? null : save,
        child: const Text('Create'),
      ),
    ],
  );
}

class _ZapretNodeEditor extends StatefulWidget {
  const _ZapretNodeEditor({required this.controller, this.node});
  final AppController controller;
  final ZapretNode? node;

  @override
  State<_ZapretNodeEditor> createState() => _ZapretNodeEditorState();
}

class _ZapretNodeEditorState extends State<_ZapretNodeEditor> {
  late final name = TextEditingController(text: widget.node?.name);
  late ExitKind exit = widget.node?.exit ?? ExitKind.direct;
  late String? profileId = widget.node?.profileId;
  String? error;
  bool saving = false;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.controller.saveZapretNode(
        id: widget.node?.id,
        name: name.text,
        exit: exit,
        profileId: profileId,
      );
      if (mounted) Navigator.pop(context);
    } catch (failure) {
      if (mounted) {
        setState(
          () =>
              error = failure is FormatException ? failure.message : '$failure',
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.node == null ? 'Add Zapret node' : 'Edit Zapret node'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: name,
          enabled: !saving,
          maxLength: 60,
          decoration: const InputDecoration(labelText: 'Zapret node name'),
          onChanged: (_) => setState(() => error = null),
        ),
        DropdownButtonFormField<ExitKind>(
          initialValue: exit,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Exit'),
          items: const [
            DropdownMenuItem(value: ExitKind.direct, child: Text('Direct')),
            DropdownMenuItem(value: ExitKind.vless, child: Text('VLESS proxy')),
          ],
          onChanged: saving
              ? null
              : (value) => setState(() {
                  exit = value!;
                  if (exit == ExitKind.vless) {
                    profileId ??= widget.controller.profiles.lastOrNull?.id;
                  }
                  error = null;
                }),
        ),
        if (exit == ExitKind.vless) ...[
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: profileId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Proxy profile'),
            items: [
              for (final profile in widget.controller.profiles)
                DropdownMenuItem(
                  value: profile.id,
                  child: Text(profile.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: saving
                ? null
                : (value) => setState(() => profileId = value),
          ),
          const SizedBox(height: 8),
          const Text(
            'Zapret targets the proxy’s outer REALITY hostname. Other connections using that hostname may also be affected.',
            style: TextStyle(color: _muted),
          ),
        ],
        if (error case final message?)
          Text(
            message,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed:
            saving ||
                name.text.trim().isEmpty ||
                (exit == ExitKind.vless && profileId == null)
            ? null
            : save,
        child: const Text('Save Zapret node'),
      ),
    ],
  );
}

class _PathEditor extends StatefulWidget {
  const _PathEditor({required this.controller, this.existing, this.onDelete});
  final AppController controller;
  final RoutePath? existing;
  final Future<bool> Function(BuildContext)? onDelete;
  @override
  State<_PathEditor> createState() => _PathEditorState();
}

class _PathEditorState extends State<_PathEditor> {
  late final TextEditingController name;
  late final List<TextEditingController> values;
  late List<ConditionKind> kinds;
  late ExitKind exit;
  String? zapretId;
  String? profileId;
  bool saving = false;
  late bool pathEnabled;
  int moveDirection = 0;
  String? saveError;
  final conditionErrors = <TextEditingController, String>{};
  final categoryChecks = <TextEditingController, Object>{};
  ZapretNode? get zapretNode => widget.controller.policy.availableZapretNodes
      .where((node) => node.id == zapretId)
      .firstOrNull;

  String? _valueError(int index, String value) {
    if (value.trim().isEmpty) return 'Enter a value.';
    if (!isValidCondition(Condition(kinds[index], value))) {
      return 'Enter a valid ${_conditionLabel(kinds[index]).toLowerCase()}.';
    }
    return null;
  }

  bool get canSave =>
      !saving &&
      categoryChecks.isEmpty &&
      conditionErrors.isEmpty &&
      name.text.trim().isNotEmpty &&
      List.generate(
        values.length,
        (i) => _valueError(i, values[i].text),
      ).every((error) => error == null) &&
      (zapretNode != null || exit != ExitKind.vless || profileId != null);

  void _fieldChanged([TextEditingController? field]) => setState(() {
    conditionErrors.remove(field);
    categoryChecks.remove(field);
    saveError = null;
  });

  Future<void> _checkCategory(TextEditingController field) async {
    final index = values.indexOf(field);
    if (!mounted || saving || index == -1) return;
    final kind = kinds[index];
    if (kind != ConditionKind.geosite && kind != ConditionKind.geoip) return;
    final value = field.text.trim();
    if (_valueError(index, value) != null) return;

    final request = Object();
    setState(() {
      conditionErrors.remove(field);
      categoryChecks[field] = request;
    });
    String? error;
    try {
      await widget.controller.validateRoutingCategory(Condition(kind, value));
    } catch (failure) {
      error = switch (failure) {
        FormatException(:final message) => message,
        StateError(:final message) => message,
        _ => 'Category validation failed. Check the installed Xray core.',
      };
    }
    if (!mounted || categoryChecks[field] != request) return;
    setState(() {
      categoryChecks.remove(field);
      if (error != null) conditionErrors[field] = error;
    });
  }

  Widget _conditionValueField(int index) {
    final field = values[index];
    return Focus(
      key: ObjectKey(field),
      canRequestFocus: false,
      onFocusChange: (focused) {
        if (!focused) _checkCategory(field);
      },
      child: TextFormField(
        controller: field,
        autovalidateMode: AutovalidateMode.onUnfocus,
        validator: (value) => _valueError(index, value ?? ''),
        forceErrorText: conditionErrors[field],
        onChanged: (_) => _fieldChanged(field),
        decoration: InputDecoration(
          labelText: 'Value',
          errorMaxLines: 3,
          helperText: categoryChecks.containsKey(field)
              ? 'Checking category…'
              : null,
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    final analysis = widget.existing == null
        ? null
        : analyzePath(widget.existing!);
    name = TextEditingController(text: widget.existing?.name ?? '');
    pathEnabled = widget.existing?.enabled ?? true;
    final conditions =
        analysis?.selector.conditions ??
        [const Condition(ConditionKind.domain, '')];
    values = conditions
        .map((condition) => TextEditingController(text: condition.value))
        .toList();
    kinds = conditions.map((condition) => condition.kind).toList();
    exit = analysis?.exit.exit ?? ExitKind.direct;
    zapretId = analysis?.processor?.id;
    profileId = analysis?.exit.profileId;
  }

  @override
  void dispose() {
    name.dispose();
    for (final value in values) {
      value.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    if (!canSave) return;
    setState(() {
      saving = true;
      saveError = null;
    });
    try {
      final policy = widget.controller.policy;
      final node = zapretNode;
      final priority =
          widget.existing?.priority ??
          (policy.paths.isEmpty
              ? 10
              : policy.paths
                        .map((path) => path.priority)
                        .reduce((a, b) => a > b ? a : b) +
                    10);
      final path = createPath(
        name: name.text.trim(),
        conditions: [
          for (var i = 0; i < values.length; i++)
            Condition(kinds[i], values[i].text.trim()),
        ],
        exit: node?.exit ?? exit,
        priority: priority,
        profileId: node == null
            ? (exit == ExitKind.vless ? profileId : null)
            : node.profileId,
        zapretNode: node,
        existingId: widget.existing?.id,
      ).copyWith(enabled: pathEnabled);
      final paths = widget.existing == null
          ? [...policy.paths, path]
          : [
              for (final item in policy.paths)
                item.id == widget.existing!.id ? path : item,
            ];
      final edited = policy.copyWith(paths: paths);
      await widget.controller.savePolicy(
        moveDirection == 0 ? edited : movePath(edited, path.id, moveDirection),
      );
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        final message = error is FormatException ? error.message : '$error';
        final field = RegExp(r'^Xray rule data rejected ([^ ]+)\.')
            .firstMatch(message);
        for (var i = 0; i < values.length; i++) {
          if (field?.group(1) ==
              '${kinds[i].name}:${values[i].text.trim().toLowerCase()}') {
            conditionErrors[values[i]] = message;
            return;
          }
        }
        saveError = message;
      });
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> delete() async {
    if (saving || widget.onDelete == null) return;
    setState(() {
      saving = true;
      saveError = null;
    });
    try {
      if (await widget.onDelete!(context) && mounted) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => saveError = error is FormatException ? error.message : '$error',
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget _orderControl(RoutePath path) {
    final paths = widget.controller.policy.paths;
    final canMoveUp = paths.any((other) => other.priority < path.priority);
    final canMoveDown = paths.any((other) => other.priority > path.priority);
    return DropdownButtonFormField<int>(
      key: const Key('pathOrder'),
      initialValue: moveDirection,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Path order'),
      items: [
        const DropdownMenuItem(value: 0, child: Text('Keep current order')),
        if (canMoveUp)
          const DropdownMenuItem(value: -1, child: Text('Move up')),
        if (canMoveDown)
          const DropdownMenuItem(value: 1, child: Text('Move down')),
      ],
      onChanged: saving
          ? null
          : (value) => setState(() => moveDirection = value!),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      20,
      5,
      20,
      MediaQuery.viewInsetsOf(context).bottom + 25,
    ),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.existing == null ? 'Add path' : 'Edit path',
            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 14),
          TextFormField(
            controller: name,
            autovalidateMode: AutovalidateMode.onUnfocus,
            validator: (value) =>
                value!.trim().isEmpty ? 'Enter a path name.' : null,
            onChanged: (_) => _fieldChanged(),
            decoration: const InputDecoration(labelText: 'Path name'),
          ),
          const SizedBox(height: 15),
          const Text(
            'Conditions · any can match',
            style: TextStyle(color: _muted),
          ),
          for (var i = 0; i < values.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Row(
                children: [
                  SizedBox(
                    width: 130,
                    child: DropdownButtonFormField<ConditionKind>(
                      key: ValueKey('condition-kind-$i-${kinds[i].name}'),
                      initialValue: kinds[i],
                      isExpanded: true,
                      decoration: const InputDecoration(
                        contentPadding: EdgeInsets.symmetric(horizontal: 8),
                      ),
                      items: [
                        for (final kind in ConditionKind.values)
                          if (!widget.controller.androidPreview ||
                              kind == kinds[i] ||
                              (kind != ConditionKind.process &&
                                  kind != ConditionKind.geosite &&
                                  kind != ConditionKind.geoip))
                            DropdownMenuItem(
                              value: kind,
                              child: Text(
                                _conditionLabel(kind),
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                      ],
                      onChanged: (kind) => setState(() {
                        conditionErrors.remove(values[i]);
                        categoryChecks.remove(values[i]);
                        saveError = null;
                        kinds[i] = kind!;
                        values[i].text = kind == ConditionKind.serviceGroup
                            ? serviceGroups.first.id
                            : '';
                      }),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: kinds[i] == ConditionKind.serviceGroup
                        ? DropdownButtonFormField<String>(
                            key: ValueKey('service-group-$i'),
                            initialValue: values[i].text,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Service',
                            ),
                            items: [
                              for (final group in serviceGroups)
                                DropdownMenuItem(
                                  value: group.id,
                                  child: Text(group.name),
                                ),
                            ],
                            onChanged: (id) => values[i].text = id!,
                          )
                        : _conditionValueField(i),
                  ),
                  if (values.length > 1)
                    IconButton(
                      onPressed: () => setState(() {
                        final removed = values.removeAt(i);
                        conditionErrors.remove(removed);
                        categoryChecks.remove(removed);
                        removed.dispose();
                        kinds.removeAt(i);
                        saveError = null;
                      }),
                      icon: const Icon(Icons.close),
                    ),
                ],
              ),
            ),
          TextButton.icon(
            onPressed: () => setState(() {
              values.add(TextEditingController());
              kinds.add(ConditionKind.ip);
            }),
            icon: const Icon(Icons.add),
            label: const Text('Add condition'),
          ),
          const SizedBox(height: 8),
          if (widget.controller.zapretInstalled != null &&
              widget.controller.policy.availableZapretNodes.isNotEmpty) ...[
            DropdownButtonFormField<String>(
              initialValue: zapretId ?? '',
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Zapret node'),
              items: [
                const DropdownMenuItem(
                  value: '',
                  child: Text('No Zapret node'),
                ),
                for (final node
                    in widget.controller.policy.availableZapretNodes)
                  DropdownMenuItem(value: node.id, child: Text(node.name)),
              ],
              onChanged: (value) => setState(() {
                zapretId = value == '' ? null : value;
                saveError = null;
              }),
            ),
            const SizedBox(height: 8),
          ],
          if (zapretNode case final node?)
            Text('Exit follows ${node.name}.')
          else
            DropdownButtonFormField<ExitKind>(
              initialValue: exit,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Exit'),
              items: const [
                DropdownMenuItem(value: ExitKind.direct, child: Text('Direct')),
                DropdownMenuItem(value: ExitKind.block, child: Text('Block')),
                DropdownMenuItem(
                  value: ExitKind.vless,
                  child: Text('VLESS proxy'),
                ),
              ],
              onChanged: (value) => setState(() {
                exit = value!;
                saveError = null;
                if (exit == ExitKind.vless) {
                  profileId = widget.controller.profiles.lastOrNull?.id;
                }
              }),
            ),
          if (zapretNode == null && exit == ExitKind.vless)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: DropdownButtonFormField<String>(
                initialValue: profileId,
                isExpanded: true,
                items: [
                  for (final profile in widget.controller.profiles)
                    DropdownMenuItem(
                      value: profile.id,
                      child: Text(profile.name),
                    ),
                ],
                onChanged: (value) => setState(() {
                  profileId = value;
                  saveError = null;
                }),
                decoration: InputDecoration(
                  labelText: 'Proxy profile',
                  errorText: widget.controller.profiles.isEmpty
                      ? 'Import a proxy profile in Settings.'
                      : null,
                ),
              ),
            ),
          if (widget.existing case final path?) ...[
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Path enabled'),
              value: pathEnabled,
              onChanged: saving
                  ? null
                  : (value) => setState(() => pathEnabled = value),
            ),
            if (widget.controller.policy.paths.length > 1) _orderControl(path),
          ],
          const SizedBox(height: 10),
          if (saveError case final message?)
            Text(
              message,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          FilledButton(
            onPressed: canSave ? save : null,
            child: const Text('Save path'),
          ),
          if (widget.onDelete != null)
            TextButton(
              onPressed: saving ? null : delete,
              child: const Text('Delete path'),
            ),
        ],
      ),
    ),
  );
}

class _ManualProfileEditor extends StatefulWidget {
  const _ManualProfileEditor({required this.controller, this.existing});
  final AppController controller;
  final VlessProfile? existing;

  @override
  State<_ManualProfileEditor> createState() => _ManualProfileEditorState();
}

class _ManualProfileEditorState extends State<_ManualProfileEditor> {
  late final TextEditingController name;
  late final TextEditingController address;
  late final TextEditingController port;
  late final TextEditingController userId;
  late final TextEditingController serverName;
  late final TextEditingController publicKey;
  late final TextEditingController shortId;
  late final TextEditingController fingerprint;
  late final TextEditingController flow;
  late final TextEditingController spiderX;
  bool showUserId = false;

  @override
  void initState() {
    super.initState();
    final profile = widget.existing;
    name = TextEditingController(text: profile?.name ?? '');
    address = TextEditingController(text: profile?.address ?? '');
    port = TextEditingController(text: profile?.port.toString() ?? '443');
    userId = TextEditingController(text: profile?.userId ?? '');
    serverName = TextEditingController(text: profile?.serverName ?? '');
    publicKey = TextEditingController(text: profile?.publicKey ?? '');
    shortId = TextEditingController(text: profile?.shortId ?? '');
    fingerprint = TextEditingController(text: profile?.fingerprint ?? 'chrome');
    flow = TextEditingController(text: profile?.flow ?? 'xtls-rprx-vision');
    spiderX = TextEditingController(text: profile?.spiderX ?? '/');
  }

  @override
  void dispose() {
    for (final field in [
      name,
      address,
      port,
      userId,
      serverName,
      publicKey,
      shortId,
      fingerprint,
      flow,
      spiderX,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    try {
      final parsedPort = int.tryParse(port.text.trim());
      if (parsedPort == null) {
        throw const FormatException('Enter a numeric VLESS port.');
      }
      await widget.controller.saveManualProfile(
        id: widget.existing?.id,
        name: name.text,
        address: address.text,
        port: parsedPort,
        userId: userId.text,
        serverName: serverName.text,
        publicKey: publicKey.text,
        shortId: shortId.text,
        fingerprint: fingerprint.text,
        flow: flow.text,
        spiderX: spiderX.text,
      );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) _showError(context, error);
    }
  }

  Widget field(
    String label,
    TextEditingController controller, {
    TextInputType? keyboardType,
    bool obscureText = false,
    Widget? suffixIcon,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 11),
    child: TextField(
      controller: controller,
      keyboardType: keyboardType,
      obscureText: obscureText,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(labelText: label, suffixIcon: suffixIcon),
    ),
  );

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      20,
      5,
      20,
      MediaQuery.viewInsetsOf(context).bottom + 25,
    ),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.existing == null
                ? 'Add VLESS profile'
                : 'Edit VLESS profile',
            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 14),
          field('Profile name', name),
          field('Server address', address),
          field('Port', port, keyboardType: TextInputType.number),
          field(
            'VLESS user ID (UUID)',
            userId,
            obscureText: !showUserId,
            suffixIcon: IconButton(
              tooltip: showUserId ? 'Hide user ID' : 'Show user ID',
              onPressed: () => setState(() => showUserId = !showUserId),
              icon: Icon(showUserId ? Icons.visibility_off : Icons.visibility),
            ),
          ),
          field('REALITY server name (SNI)', serverName),
          field('REALITY public key', publicKey),
          field('REALITY short ID', shortId),
          field('Fingerprint', fingerprint),
          field('Flow', flow),
          field('SpiderX', spiderX),
          const SizedBox(height: 4),
          FilledButton(onPressed: save, child: const Text('Save profile')),
        ],
      ),
    ),
  );
}

class _SettingsScreen extends StatefulWidget {
  const _SettingsScreen({required this.controller});
  final AppController controller;
  @override
  State<_SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<_SettingsScreen> {
  late final Future<String?> appVersion = _readAppVersion();

  Future<String?> _readAppVersion() async {
    try {
      return await const MethodChannel('uni_vpn/app_info')
          .invokeMethod<String>('version');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  final link = TextEditingController();
  final subscription = TextEditingController();
  @override
  void dispose() {
    link.dispose();
    subscription.dispose();
    super.dispose();
  }

  Future<void> import() async {
    try {
      await widget.controller.importProfile(link.text);
      link.clear();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Profile imported.')));
      }
    } catch (error) {
      if (mounted) _showError(context, error);
    }
  }

  Future<void> editProfile([VlessProfile? profile]) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: _surface,
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (context) => _ManualProfileEditor(
        controller: widget.controller,
        existing: profile,
      ),
    );
  }

  Future<void> deleteProfile(VlessProfile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete profile?'),
        content: Text('Remove ${profile.name} from this device?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.controller.deleteProfile(profile.id);
    } catch (error) {
      if (mounted) _showError(context, error);
    }
  }

  Future<void> importSubscription() async {
    try {
      final count = await widget.controller.importSubscription(
        subscription.text,
      );
      subscription.clear();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Imported $count subscription profiles.')),
        );
      }
    } catch (error) {
      if (mounted) _showError(context, error);
    }
  }

  Future<void> refreshSubscription() async {
    try {
      final count = await widget.controller.refreshSubscription();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Updated $count subscription profiles.')),
        );
      }
    } catch (error) {
      if (mounted) _showError(context, error);
    }
  }

  Future<void> installZapret() async {
    try {
      await widget.controller.installZapret();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.controller.selectedZapretStrategy == null
                  ? 'Zapret updated. Select a strategy for this release before connecting.'
                  : 'Verified Zapret release installed.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) _showError(context, error);
    }
  }

  Future<void> installXray() async {
    try {
      await widget.controller.installXray();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Verified Xray core installed.')),
        );
      }
    } catch (error) {
      if (mounted) _showError(context, error);
    }
  }

  Future<void> selectZapretStrategy(String strategy) async {
    try {
      await widget.controller.selectZapretStrategy(strategy);
    } catch (error) {
      if (mounted) _showError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      const Text(
        'CONFIGURATION',
        style: TextStyle(
          color: _amber,
          fontSize: 11,
          letterSpacing: 2,
          fontWeight: FontWeight.bold,
        ),
      ),
      const SizedBox(height: 6),
      const Text(
        'Settings',
        style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 16),
      _SettingsCard(
        title: 'VLESS + REALITY',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final profile in widget.controller.profiles)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(profile.name),
                subtitle: Text(profile.endpoint),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Edit ${profile.name}',
                      onPressed: () => editProfile(profile),
                      icon: const Icon(Icons.edit_outlined),
                    ),
                    IconButton(
                      tooltip: 'Delete ${profile.name}',
                      onPressed: () => deleteProfile(profile),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
              ),
            TextButton.icon(
              onPressed: () => editProfile(),
              icon: const Icon(Icons.add),
              label: const Text('Enter profile manually'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: link,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'VLESS link',
                hintText: 'vless://…',
              ),
            ),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: import,
              child: const Text('Import profile'),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: subscription,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'HTTPS subscription URL',
              ),
            ),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: importSubscription,
              child: const Text('Import subscription'),
            ),
            if (widget.controller.subscriptionUrl != null)
              TextButton(
                onPressed: refreshSubscription,
                child: const Text('Refresh saved subscription'),
              ),
          ],
        ),
      ),
      if (!widget.controller.androidPreview) const SizedBox(height: 13),
      if (!widget.controller.androidPreview)
        _SettingsCard(
          title: 'Zapret',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.controller.zapretStrategies.isNotEmpty) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: ValueKey(widget.controller.selectedZapretStrategy),
                  initialValue: widget.controller.selectedZapretStrategy,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Zapret strategy',
                  ),
                  items: [
                    for (final strategy in widget.controller.zapretStrategies)
                      DropdownMenuItem(
                        value: strategy,
                        child: Text(strategy, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: widget.controller.busy
                      ? null
                      : (value) {
                          if (value != null) selectZapretStrategy(value);
                        },
                ),
              ],
              if (widget.controller.zapretInstalled == null)
                FilledButton.icon(
                  onPressed:
                      widget.controller.busy ||
                          widget.controller.zapretBusy ||
                          widget.controller.status == ConnectionStatus.connected
                      ? null
                      : installZapret,
                  icon: const Icon(Icons.download),
                  label: Text(
                    widget.controller.zapretBusy
                        ? 'Installing...'
                        : 'Install verified release',
                  ),
                ),
              if (widget.controller.zapretInstalled != null) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: widget.controller.canTestZapret
                      ? () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => _ZapretTestsScreen(
                              controller: widget.controller,
                            ),
                          ),
                        )
                      : null,
                  child: const Text('Test all strategies'),
                ),
                if (widget.controller.zapretTestProgress != null ||
                    widget.controller.zapretTestReport != null ||
                    widget.controller.zapretTestError != null)
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _ZapretTestsScreen(
                          controller: widget.controller,
                          start: false,
                        ),
                      ),
                    ),
                    child: Text(
                      widget.controller.zapretTestProgress == null
                          ? 'View test results'
                          : 'View running test',
                    ),
                  ),
              ],
            ],
          ),
        ),
      if (widget.controller.trafficLog case final log?) ...[
        const SizedBox(height: 13),
        _SettingsCard(
          title: 'Traffic logs',
          child: OutlinedButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    TrafficLogScreen(log: log, controller: widget.controller),
              ),
            ),
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('View live logs'),
          ),
        ),
      ],
      const SizedBox(height: 13),
      _SettingsCard(
        title: 'Versions',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FutureBuilder<String?>(
              future: appVersion,
              builder: (context, snapshot) =>
                  Text('Uni VPN ${snapshot.data ?? 'version unavailable'}'),
            ),
            if (widget.controller.xrayInstalled) Text('Xray core $xrayVersion'),
            if (widget.controller.zapretInstalled != null)
              Text('Zapret v${widget.controller.zapretRelease.version}'),
            if (!widget.controller.androidPreview &&
                !widget.controller.xrayInstalled) ...[
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed:
                    widget.controller.busy ||
                        widget.controller.status == ConnectionStatus.connected
                    ? null
                    : installXray,
                icon: const Icon(Icons.download),
                label: Text(
                  widget.controller.xrayBusy
                      ? 'Installing...'
                      : 'Install verified Xray core',
                ),
              ),
            ],
          ],
        ),
      ),
    ],
  );
}

class _ZapretTestsScreen extends StatefulWidget {
  const _ZapretTestsScreen({required this.controller, this.start = true});
  final AppController controller;
  final bool start;

  @override
  State<_ZapretTestsScreen> createState() => _ZapretTestsScreenState();
}

class _ZapretTestsScreenState extends State<_ZapretTestsScreen> {
  @override
  void initState() {
    super.initState();
    if (widget.start) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        try {
          await widget.controller.testZapretStrategies();
        } catch (error) {
          if (mounted && widget.controller.zapretTestError == null) {
            _showError(context, error);
          }
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final progress = controller.zapretTestProgress;
        final report = controller.zapretTestReport;
        return Scaffold(
          appBar: AppBar(title: const Text('Zapret strategy tests')),
          bottomNavigationBar: progress == null
              ? null
              : SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: FilledButton(
                      onPressed: controller.zapretTestCancelling
                          ? null
                          : controller.stopZapretTests,
                      child: const Text('Cancel'),
                    ),
                  ),
                ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (progress != null)
                Text(
                  controller.zapretTestCancelling ? 'Cancelling…' : progress,
                ),
              if (controller.zapretTestError case final message?)
                Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (report != null) ...[
                if (controller.zapretTestCancelled)
                  const Text('Test cancelled.'),
                if (report.baseline.isNotEmpty)
                  _ZapretCheckRow(
                    label: 'Direct baseline',
                    checks: report.baseline,
                    details: report.baselineDetails,
                  ),
                for (final result in report.results)
                  _ZapretCheckRow(
                    label: result.strategy,
                    checks: result.checks,
                    details: result.details,
                    error: result.error,
                  ),
                if (progress == null && controller.zapretTestError == null &&
                    !controller.zapretTestCancelled) ...[
                  for (final (target, name) in [
                    (ZapretTarget.discord, 'Discord'),
                    (ZapretTarget.youtube, 'YouTube'),
                  ])
                    if (report.bestImprovement(target) case final best?)
                      Text('$name: ${best.strategy} · ${best.gained} gained, ${best.lost} lost')
                    else
                      Text('$name: no new HTTPS checks passed.'),
                  if (report.recommendedStrategy case final recommended?)
                    Text(
                      controller.zapretTestApplied
                          ? 'Selected best observed strategy: $recommended'
                          : 'Best observed strategy (not selected): $recommended',
                    )
                  else
                    const Text('No strategy was selected automatically.'),
                ],
              ],
            ],
          ),
        );
      },
    );
  }
}

class _ZapretCheckRow extends StatelessWidget {
  const _ZapretCheckRow({
    required this.label,
    required this.checks,
    required this.details,
    this.error,
  });

  final String label;
  final Map<ZapretTarget, Duration?> checks;
  final Map<ZapretTarget, List<ZapretCheck>> details;
  final String? error;

  TextSpan _status(ZapretTarget target) {
    if (details[target] case final rows?) {
      final https = rows.where((row) => !row.ping);
      final passed = https.where((row) => row.elapsed != null).length;
      final color = passed == https.length
          ? const Color(0xFF83D89A)
          : passed == 0 ? const Color(0xFFFF8D8D) : _amber;
      return TextSpan(text: '$passed/${https.length} HTTPS', style: TextStyle(color: color));
    }
    if (!checks.containsKey(target)) {
      return const TextSpan(
        text: 'not tested',
        style: TextStyle(color: _muted),
      );
    }
    return checks[target] == null
        ? const TextSpan(
            text: 'failed',
            style: TextStyle(color: Color(0xFFFF8D8D)),
          )
        : const TextSpan(
            text: 'passed',
            style: TextStyle(color: Color(0xFF83D89A)),
          );
  }

  @override
  Widget build(BuildContext context) {
    final summary = Text.rich(
      TextSpan(
        style: const TextStyle(color: _muted, fontSize: 12),
        children: [
          TextSpan(text: '$label: Discord '),
          _status(ZapretTarget.discord),
          const TextSpan(text: ', YouTube '),
          _status(ZapretTarget.youtube),
          if (error != null) TextSpan(text: ' · $error'),
        ],
      ),
    );
    if (details.isEmpty) {
      return Padding(padding: const EdgeInsets.only(top: 10), child: summary);
    }
    return ExpansionTile(
      title: summary,
      tilePadding: EdgeInsets.zero,
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final rows in details.values)
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text.rich(TextSpan(children: [
                TextSpan(text: '${row.label}: '),
                TextSpan(
                  text: row.outcome,
                  style: TextStyle(color: row.elapsed == null
                      ? const Color(0xFFFF8D8D) : const Color(0xFF83D89A)),
                ),
              ]), style: const TextStyle(fontSize: 12)),
            ),
      ],
    );
  }
}

class _RouteInspector extends StatefulWidget {
  const _RouteInspector({required this.controller});
  final AppController controller;

  @override
  State<_RouteInspector> createState() => _RouteInspectorState();
}

class _RouteInspectorState extends State<_RouteInspector> {
  final inspectDomain = TextEditingController();
  final inspectIp = TextEditingController();
  RouteInspection? inspectedResult;
  RoutingPolicy? inspectedPolicy;
  String inspectionNote = '';
  String? inspectionError;
  bool inspecting = false;
  @override
  void dispose() {
    inspectDomain.dispose();
    inspectIp.dispose();
    super.dispose();
  }

  Future<void> inspect() async {
    if (inspecting) return;
    final domain = inspectDomain.text;
    final ip = inspectIp.text;
    bool queryIsCurrent() =>
        domain == inspectDomain.text && ip == inspectIp.text;

    setState(() {
      inspecting = true;
      inspectedResult = null;
      inspectionError = null;
    });
    try {
      final report = await widget.controller.inspectDestination(
        domain: domain,
        ip: ip,
      );
      if (mounted && queryIsCurrent()) {
        setState(() {
          inspectedResult = report.result;
          inspectedPolicy = report.policy;
          inspectionNote = report.note;
        });
      }
    } on FormatException catch (error) {
      if (mounted && queryIsCurrent()) {
        setState(() => inspectionError = error.message);
      }
    } catch (error) {
      if (mounted && queryIsCurrent()) _showError(context, error);
    } finally {
      if (mounted) setState(() => inspecting = false);
    }
  }

  void clearInspection(String _) {
    if (inspectedResult == null && inspectionError == null) return;
    setState(() {
      inspectedResult = null;
      inspectionError = null;
    });
  }

  Widget inspectionResult() {
    final inspection = inspectedResult;
    if (inspection == null) return const SizedBox.shrink();
    if (!identical(inspectedPolicy, widget.controller.policy)) {
      return const Text('Policy changed. Inspect the destination again.');
    }
    final winner = inspection.winner;
    final analysis = winner == null ? null : analyzePath(winner);
    final exit = analysis?.exit.exit ?? inspection.defaultExit;
    final profileId =
        analysis?.exit.profileId ?? widget.controller.policy.defaultProfileId;
    final profiles = widget.controller.profiles.where(
      (profile) => profile.id == profileId,
    );
    final candidate = winner == null
        ? 'Other → ${inspection.defaultExit.name}'
        : '${winner.name} → ${analyzePath(winner).processor == null ? '' : 'Zapret → '}${analyzePath(winner).exit.exit!.name}';
    final warning = inspection.uncertain.isEmpty
        ? ''
        : 'Earlier rules need geodata or a resolved IP: ${inspection.uncertain.map((path) => path.name).join(', ')}. This candidate is not confirmed.';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(candidate, style: const TextStyle(color: _amber)),
          if (inspectionNote.isNotEmpty)
            Text(
              inspectionNote,
              style: const TextStyle(color: _muted, fontSize: 12),
            ),
          if (analysis != null)
            Text(
              'Conditions (OR): ${analysis.selector.conditions.map((condition) => '${_conditionLabel(condition.kind)}: ${condition.value}').join(' OR ')}',
            ),
          Text(
            'Processing: ${widget.controller.androidPreview ? 'Phone' : 'PC'} → ${analysis?.processor == null ? '' : 'Zapret → '}${exit.name}',
          ),
          if (exit == ExitKind.vless)
            Text(
              'Proxy profile: ${profiles.isEmpty ? 'Unavailable profile' : profiles.first.name}',
            ),
          Text(
            'Routing state: ${widget.controller.status.name}. Policy preview; no traffic has been observed.',
          ),
          const Text(
            'Domain matching depends on DNS and sniffing. Encrypted DNS and QUIC can affect matching. One page can use several routes.',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
          if (warning.isNotEmpty)
            Text(warning, style: const TextStyle(color: _muted, fontSize: 12)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _SettingsCard(
    title: 'Route inspector',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Inspect the first matching path. Geosite and GeoIP results need live rule-data evaluation.',
          style: TextStyle(color: _muted, fontSize: 12),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: inspectDomain,
          onChanged: clearInspection,
          decoration: const InputDecoration(
            labelText: 'Domain',
            hintText: 'chatgpt.com',
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: inspectIp,
          onChanged: clearInspection,
          decoration: const InputDecoration(
            labelText: 'Resolved IP (optional)',
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: inspecting ? null : inspect,
          child: const Text('Inspect route'),
        ),
        if (inspectionError case final error?)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        inspectionResult(),
      ],
    ),
  );
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: _surface,
      border: Border.all(color: _border),
      borderRadius: BorderRadius.circular(15),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 17,
            color: _amber,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 10),
        child,
      ],
    ),
  );
}

void _showError(BuildContext context, Object error) {
  final message = error is FormatException
      ? error.message
      : error.toString().replaceFirst('Bad state: ', '');
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}
