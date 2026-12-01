import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:uni_vpn_client/application/android_backend.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const enabled = bool.fromEnvironment('UNI_VPN_ANDROID_TUN_TEST');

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
}
