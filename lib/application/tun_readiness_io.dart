import 'dart:async';
import 'dart:convert';
import 'dart:io';

class TunSnapshot {
  const TunSnapshot({
    required this.interfaceName,
    required this.up,
    required this.hasDefaultRoute,
    required this.bestRouteInterface,
    required this.dnsServers,
  });

  final String interfaceName;
  final bool up;
  final bool hasDefaultRoute;
  final String bestRouteInterface;
  final List<String> dnsServers;

  bool get ready =>
      up &&
      hasDefaultRoute &&
      bestRouteInterface == interfaceName &&
      dnsServers.contains('1.1.1.1') &&
      dnsServers.contains('8.8.8.8');

  factory TunSnapshot.fromJson(String text, String interfaceName) {
    final data = jsonDecode(text) as Map<String, dynamic>;
    return TunSnapshot(
      interfaceName: interfaceName,
      up: data['up'] == true,
      hasDefaultRoute: data['hasDefaultRoute'] == true,
      bestRouteInterface: data['bestRouteInterface'] as String? ?? '',
      dnsServers: (data['dnsServers'] as List<dynamic>? ?? []).cast<String>(),
    );
  }
}

class WindowsTunReadiness {
  WindowsTunReadiness({
    this.interfaceName = 'uni-vpn',
    this.attempts = 6,
    Future<String> Function(String interfaceName)? readSnapshot,
  }) : _readSnapshot = readSnapshot ?? _readWindowsSnapshot {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(interfaceName)) {
      throw ArgumentError.value(interfaceName, 'interfaceName');
    }
    if (attempts < 1) throw ArgumentError.value(attempts, 'attempts');
  }

  final String interfaceName;
  final int attempts;
  final Future<String> Function(String interfaceName) _readSnapshot;

  Future<void> verify() async {
    for (var attempt = 0; attempt < attempts; attempt++) {
      try {
        final snapshot = TunSnapshot.fromJson(
          await _readSnapshot(interfaceName),
          interfaceName,
        );
        if (snapshot.ready) return;
      } on FormatException {
        // A transient adapter query is retried while Xray finishes setup.
      }
      if (attempt < attempts - 1) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    throw StateError(
      'The $interfaceName TUN route or DNS is not active. Check administrator rights and other VPN clients.',
    );
  }
}

Future<String> _readWindowsSnapshot(String interfaceName) async {
  final script =
      '''
\$ErrorActionPreference = 'Stop'
\$adapter = Get-NetAdapter -Name '$interfaceName' -ErrorAction Stop
\$defaultRoutes = @(Get-NetRoute -InterfaceIndex \$adapter.ifIndex -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue)
\$bestRoutes = @(Find-NetRoute -RemoteIPAddress '1.1.1.1' -ErrorAction Stop | Where-Object { \$_.DestinationPrefix -eq '0.0.0.0/0' })
\$dns = @(Get-DnsClientServerAddress -InterfaceIndex \$adapter.ifIndex -AddressFamily IPv4 -ErrorAction Stop | ForEach-Object { \$_.ServerAddresses })
\$bestName = if (\$bestRoutes.Count -gt 0) { [string]\$bestRoutes[0].InterfaceAlias } else { '' }
[pscustomobject]@{
  up = \$adapter.Status -eq 'Up'
  hasDefaultRoute = \$defaultRoutes.Count -gt 0
  bestRouteInterface = \$bestName
  dnsServers = \$dns
} | ConvertTo-Json -Compress
''';
  final process = await Process.start('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-WindowStyle',
    'Hidden',
    '-Command',
    script,
  ]);
  final output = process.stdout.transform(utf8.decoder).join();
  process.stderr.drain<void>();
  final exitCode = await process.exitCode.timeout(
    const Duration(seconds: 8),
    onTimeout: () async {
      process.kill();
      await process.exitCode.timeout(const Duration(seconds: 2));
      throw TimeoutException('TUN route check timed out.');
    },
  );
  final text = await output;
  if (exitCode != 0) return '{}';
  return text;
}
