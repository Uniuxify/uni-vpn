import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'process_shutdown_io.dart';

typedef _StartRoutingQuery = Future<Process> Function(List<String> arguments);

class TunSnapshot {
  const TunSnapshot({
    required this.interfaceName,
    required this.up,
    required this.hasDefaultRoute,
    required this.bestRouteInterface,
    required this.secondaryDnsRouteInterface,
    required this.hasIPv6DefaultRoute,
    required this.bestIPv6RouteInterface,
    required this.dnsServers,
  });

  final String interfaceName;
  final bool up;
  final bool hasDefaultRoute;
  final String bestRouteInterface;
  final String secondaryDnsRouteInterface;
  final bool hasIPv6DefaultRoute;
  final String bestIPv6RouteInterface;
  final List<String> dnsServers;

  String? get problem {
    if (!up) return 'The TUN adapter is missing or down.';
    if (!hasDefaultRoute) return 'The TUN adapter has no IPv4 default route.';
    if (bestRouteInterface.isEmpty) {
      return 'Windows found no IPv4 route to the DNS probe.';
    }
    if (bestRouteInterface != interfaceName) {
      return 'Windows selected another adapter for the IPv4 DNS probe. Disconnect any other active VPN and retry.';
    }
    if (secondaryDnsRouteInterface != interfaceName) {
      return 'Windows did not select the TUN adapter for secondary IPv4 DNS. Disconnect any other active VPN and retry.';
    }
    if (!hasIPv6DefaultRoute) {
      return 'The TUN adapter has no IPv6 default route.';
    }
    if (bestIPv6RouteInterface.isEmpty) {
      return 'Windows found no route to the IPv6 routing probe.';
    }
    if (bestIPv6RouteInterface != interfaceName) {
      return 'Windows selected another adapter for the IPv6 routing probe. Disconnect any other active VPN and retry.';
    }
    if (!dnsServers.contains('1.1.1.1') || !dnsServers.contains('8.8.8.8')) {
      return 'The TUN adapter is missing its expected IPv4 DNS servers.';
    }
    return null;
  }

  factory TunSnapshot.fromJson(String text, String interfaceName) {
    final data = jsonDecode(text);
    if (data is! Map<String, dynamic> ||
        data['up'] is! bool ||
        data['hasDefaultRoute'] is! bool ||
        data['bestRouteInterface'] is! String ||
        data['secondaryDnsRouteInterface'] is! String ||
        data['hasIPv6DefaultRoute'] is! bool ||
        data['bestIPv6RouteInterface'] is! String ||
        data['dnsServers'] is! List ||
        (data['dnsServers'] as List).any((value) => value is! String)) {
      throw const FormatException('Invalid TUN snapshot.');
    }
    return TunSnapshot(
      interfaceName: interfaceName,
      up: data['up'] == true,
      hasDefaultRoute: data['hasDefaultRoute'] == true,
      bestRouteInterface: data['bestRouteInterface'] as String,
      secondaryDnsRouteInterface: data['secondaryDnsRouteInterface'] as String,
      hasIPv6DefaultRoute: data['hasIPv6DefaultRoute'] as bool,
      bestIPv6RouteInterface: data['bestIPv6RouteInterface'] as String,
      dnsServers: (data['dnsServers'] as List).cast<String>(),
    );
  }
}

class WindowsTunReadiness {
  WindowsTunReadiness({
    this.interfaceName = 'uni-vpn',
    this.attempts = 6,
    this._readSnapshot,
    this._startProcess,
  }) {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(interfaceName)) {
      throw ArgumentError.value(interfaceName, 'interfaceName');
    }
    if (attempts < 1) throw ArgumentError.value(attempts, 'attempts');
  }

  final String interfaceName;
  final int attempts;
  final Future<String> Function(String interfaceName)? _readSnapshot;
  final _StartRoutingQuery? _startProcess;

  Future<void> verify({
    Completer<void>? cancellation,
    void Function(Process?)? trackQuery,
  }) async {
    var lastProblem =
        'Could not read the Windows TUN adapter, route, and DNS settings.';
    for (var attempt = 0; attempt < attempts; attempt++) {
      _checkCancelled(cancellation);
      try {
        final text =
            await (_readSnapshot?.call(interfaceName) ??
                _readWindowsSnapshot(
                  interfaceName,
                  cancellation,
                  _startProcess,
                  trackQuery,
                ));
        _checkCancelled(cancellation);
        final snapshot = TunSnapshot.fromJson(text, interfaceName);
        final problem = snapshot.problem;
        if (problem == null) return;
        lastProblem = problem;
      } on FormatException {
        // A transient adapter query is retried while Xray finishes setup.
      } on TimeoutException catch (error) {
        lastProblem = error.message ?? lastProblem;
      }
      if (attempt < attempts - 1) {
        await Future.any<void>([
          Future<void>.delayed(const Duration(milliseconds: 500)),
          if (cancellation != null) cancellation.future,
        ]);
      }
    }
    throw StateError(lastProblem);
  }
}

Future<int> findWindowsPhysicalInterface() async {
  const script = r'''
$ErrorActionPreference = 'Stop'
$best = Find-NetRoute -RemoteIPAddress '1.1.1.1' | Where-Object DestinationPrefix | Select-Object -First 1
if (-not $best) { exit 1 }
$physical = @(Get-NetAdapter -Physical | Where-Object { $_.ifIndex -eq $best.InterfaceIndex -and $_.Status -eq 'Up' })
if ($physical.Count -ne 1) { exit 1 }
$best.InterfaceIndex
''';
  final index = int.tryParse((await _queryWindowsRouting(script) ?? '').trim());
  if (index == null || index <= 0) {
    throw StateError(
      'Zapret needs an active physical IPv4 route. Disconnect other VPNs or reconnect your network, then try again.',
    );
  }
  return index;
}

void _checkCancelled(Completer<void>? cancellation) {
  if (cancellation?.isCompleted == true) {
    throw StateError('Windows TUN readiness check cancelled.');
  }
}

Future<String> _readWindowsSnapshot(
  String interfaceName,
  Completer<void>? cancellation,
  _StartRoutingQuery? startProcess,
  void Function(Process?)? trackQuery,
) async {
  final script =
      '''
\$ErrorActionPreference = 'Stop'
\$adapter = Get-NetAdapter -ErrorAction Stop | Where-Object { \$_.Name -eq '$interfaceName' }
if (-not \$adapter) {
  '{"up":false,"hasDefaultRoute":false,"bestRouteInterface":"","secondaryDnsRouteInterface":"","hasIPv6DefaultRoute":false,"bestIPv6RouteInterface":"","dnsServers":[]}'
  exit 0
}
\$defaultRoutes = @(Get-NetRoute -InterfaceIndex \$adapter.ifIndex -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue)
\$bestRoutes = @(Find-NetRoute -RemoteIPAddress '1.1.1.1' -ErrorAction SilentlyContinue | Where-Object { \$_.DestinationPrefix })
\$secondaryDnsRoute = Find-NetRoute -RemoteIPAddress '8.8.8.8' -ErrorAction SilentlyContinue | Where-Object DestinationPrefix | Select-Object -First 1
\$ipv6DefaultRoutes = @(Get-NetRoute -InterfaceIndex \$adapter.ifIndex -DestinationPrefix '::/0' -ErrorAction SilentlyContinue)
\$ipv6BestRoutes = @(Find-NetRoute -RemoteIPAddress '2606:4700:4700::1111' -ErrorAction SilentlyContinue | Where-Object { \$_.DestinationPrefix })
\$dns = @(Get-DnsClientServerAddress -InterfaceIndex \$adapter.ifIndex -AddressFamily IPv4 -ErrorAction Stop | ForEach-Object { \$_.ServerAddresses })
\$bestName = if (\$bestRoutes.Count -gt 0) { [string]\$bestRoutes[0].InterfaceAlias } else { '' }
\$ipv6BestName = if (\$ipv6BestRoutes.Count -gt 0) { [string]\$ipv6BestRoutes[0].InterfaceAlias } else { '' }
[pscustomobject]@{
  up = \$adapter.Status -eq 'Up'
  hasDefaultRoute = \$defaultRoutes.Count -gt 0
  bestRouteInterface = \$bestName
  secondaryDnsRouteInterface = [string]\$secondaryDnsRoute.InterfaceAlias
  hasIPv6DefaultRoute = \$ipv6DefaultRoutes.Count -gt 0
  bestIPv6RouteInterface = \$ipv6BestName
  dnsServers = \$dns
} | ConvertTo-Json -Compress
''';
  return await _queryWindowsRouting(
        script,
        cancellation: cancellation,
        startProcess: startProcess,
        trackQuery: trackQuery,
      ) ??
      '{}';
}

Future<String?> _queryWindowsRouting(
  String script, {
  Completer<void>? cancellation,
  _StartRoutingQuery? startProcess,
  void Function(Process?)? trackQuery,
}) async {
  final arguments = [
    '-NoProfile',
    '-NonInteractive',
    '-WindowStyle',
    'Hidden',
    '-Command',
    script,
  ];
  final process =
      await (startProcess?.call(arguments) ??
          Process.start('powershell.exe', arguments));
  trackQuery?.call(process);
  final output = process.stdout.transform(utf8.decoder).join();
  process.stderr.drain<void>();
  final int? exitCode;
  try {
    exitCode = await Future.any<int?>([
      process.exitCode,
      if (cancellation != null) cancellation.future.then((_) => null),
    ]).timeout(const Duration(seconds: 8));
  } on TimeoutException {
    await stopOwnedProcess(process, 'Windows route check');
    trackQuery?.call(null);
    throw TimeoutException('TUN route check timed out.');
  }
  if (exitCode == null) {
    await stopOwnedProcess(process, 'Windows route check');
  }
  trackQuery?.call(null);
  _checkCancelled(cancellation);
  final text = await output;
  return exitCode == 0 ? text : null;
}
