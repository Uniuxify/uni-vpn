import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:uni_vpn_client/application/android_backend.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const enabled = bool.fromEnvironment('UNI_VPN_ANDROID_TUN_TEST');
  const fixturePort = int.fromEnvironment('UNI_VPN_ANDROID_HTTP_FIXTURE_PORT');

  testWidgets(
    'Android live logs show the Block decision from the running TUN',
    (tester) async {
      const address = '192.0.2.82';
      const port = 17862;
      final policy = RoutingPolicy(
        paths: [
          createPath(
            name: 'Block probe',
            conditions: [const Condition(ConditionKind.ip, address)],
            exit: ExitKind.block,
            priority: 0,
          ),
        ],
      );
      final backend = AndroidVpnBackend();
      try {
        await backend.connect(
          compileXrayConfig(policy, [], platform: XrayPlatform.android),
        );
        final log = backend.coreDiagnostics.trafficLog;
        log.setRecording(true);
        StreamSubscription<List<int>>? response;
        Socket? socket;
        try {
          socket = await Socket.connect(
            address,
            port,
            timeout: const Duration(seconds: 2),
          );
          response = socket.listen((_) {}, onError: (Object _) {});
          socket.add([0]);
        } on SocketException {
          // A blocked outbound can abort the TCP connection.
        } finally {
          await response?.cancel();
          socket?.destroy();
        }
        final wait = Stopwatch()..start();
        while (!log.entries.any(
              (entry) =>
                  entry.destination == 'tcp:$address:$port' &&
                  entry.route == 'Block',
            ) &&
            wait.elapsed < const Duration(seconds: 7)) {
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
        expect(
          log.entries
              .where((entry) => entry.destination == 'tcp:$address:$port')
              .map((entry) => entry.route),
          contains('Block'),
        );
        log.setRecording(false);
        expect(log.entries, isEmpty);
      } finally {
        try {
          await backend.disconnect();
        } finally {
          backend.detach();
        }
      }
    },
    skip: !Platform.isAndroid || !enabled,
  );

  testWidgets('Android TUN delivers a Direct response while Other is blocked', (
    tester,
  ) async {
    const host = '10.0.2.2'; // Android emulator alias for the host loopback.
    final policy = RoutingPolicy(
      defaultExit: ExitKind.block,
      paths: [
        createPath(
          name: 'Host fixture',
          conditions: [const Condition(ConditionKind.ip, host)],
          exit: ExitKind.direct,
          priority: 0,
        ),
      ],
    );
    final backend = AndroidVpnBackend();
    Socket? socket;
    try {
      await backend.connect(
        compileXrayConfig(policy, [], platform: XrayPlatform.android),
      );
      final log = backend.coreDiagnostics.trafficLog;
      log.setRecording(true);
      socket = await Socket.connect(
        host,
        fixturePort,
        timeout: const Duration(seconds: 3),
      );
      socket.write(
        'GET /uni-vpn-tun.txt HTTP/1.1\r\nHost: $host\r\nConnection: close\r\n\r\n',
      );
      await socket.flush();
      final reply = await socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 6));
      expect(reply, matches(r'^HTTP/1\.[01] 200 '));
      expect(reply, endsWith('Uni VPN Android loopback fixture'));

      final wait = Stopwatch()..start();
      List<String> routes() => log.entries
          .where((entry) => entry.destination == 'tcp:$host:$fixturePort')
          .map((entry) => entry.route)
          .toList();
      while (routes().isEmpty && wait.elapsed < const Duration(seconds: 7)) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      expect(routes(), contains('Direct'));
    } finally {
      socket?.destroy();
      try {
        await backend.disconnect();
      } finally {
        backend.detach();
      }
    }
  }, skip: !Platform.isAndroid || !enabled || fixturePort == 0);
}
