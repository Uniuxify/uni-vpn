import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/private_config_directory.dart';
import 'package:uni_vpn_client/application/subscription_client.dart';
import 'package:uni_vpn_client/domain/policy.dart';
import 'package:uni_vpn_client/domain/xray_config.dart';

void main() {
  final fixture = File('secrets/subscription-url.txt');
  final executable = File('runtime/xray/v26.10.31/xray.exe').absolute;
  final enabled = Platform.environment['UNI_VPN_LIVE_TEST'] == '1';
  for (final stun in [false, true]) {
    test(
      'private VLESS profile transports UDP ${stun ? 'STUN' : 'DNS'} requests and replies',
      () async {
        final subscription = SubscriptionClient();
        Directory? root;
        Process? process;
        RawDatagramSocket? client;
        try {
          final profiles = await subscription.fetch(
            (await fixture.readAsString()).trim(),
          );
          final profile = profiles.first;
          final reserved = await RawDatagramSocket.bind('127.0.0.1', 0);
          final port = reserved.port;
          reserved.close();
          final config = compileXrayConfig(
            const RoutingPolicy().withDefaultExit(
              ExitKind.vless,
              profileId: profile.id,
            ),
            [profile],
          );
          // Replace capture only: keep the compiled outbound and default UDP rule.
          config['inbounds'] = [
            {
              'listen': '127.0.0.1',
              'port': port,
              'protocol': 'dokodemo-door',
              'settings': {
                'address': stun ? 'stun.cloudflare.com' : '1.1.1.1',
                'port': stun ? 3478 : 53,
                'network': 'udp',
              },
            },
          ];
          root = await Directory.systemTemp.createTemp('uni-vpn-live-udp-');
          final file = await PrivateConfigDirectory(root).prepare();
          await file.writeAsString(jsonEncode(config), flush: true);
          process = await Process.start(
            executable.path,
            ['run', '-c', file.path],
            environment: {'XRAY_LOCATION_ASSET': executable.parent.path},
          );
          process.stdout.drain<void>();
          process.stderr.drain<void>();
          client = await RawDatagramSocket.bind('127.0.0.1', 0);
          final replies = StreamController<List<int>>();
          final socket = client;
          final listener = socket.listen((event) {
            if (event != RawSocketEvent.read) return;
            final datagram = socket.receive();
            if (datagram != null && datagram.port == port) {
              replies.add(datagram.data);
            }
          });
          final response = replies.stream.first.timeout(
            const Duration(seconds: 12),
          );
          // Ordinary A query for example.com, with a fixed transaction ID.
          final query = stun
              ? <int>[
                  0,
                  1,
                  0,
                  0,
                  0x21,
                  0x12,
                  0xa4,
                  0x42,
                  ...List<int>.generate(12, (index) => index + 1),
                ]
              : <int>[
                  0x55,
                  0x4e,
                  1,
                  0,
                  0,
                  1,
                  0,
                  0,
                  0,
                  0,
                  0,
                  0,
                  7,
                  101,
                  120,
                  97,
                  109,
                  112,
                  108,
                  101,
                  3,
                  99,
                  111,
                  109,
                  0,
                  0,
                  1,
                  0,
                  1,
                ];
          final timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
            socket.send(query, InternetAddress.loopbackIPv4, port);
          });
          try {
            final packet = await response;
            if (stun) {
              expect(packet.length, greaterThan(20));
              expect(packet.sublist(0, 2), [
                1,
                1,
              ], reason: 'STUN binding must succeed.');
              expect(
                packet.sublist(4, 20),
                query.sublist(4, 20),
                reason: 'Cookie and transaction ID must match.',
              );
              expect(packet.length, 20 + packet[2] * 256 + packet[3]);
            } else {
              expect(packet.length, greaterThan(12));
              expect(packet.sublist(0, 2), [0x55, 0x4e]);
              expect(packet[2] & 0x80, 0x80, reason: 'Must be a DNS response.');
              expect(packet[3] & 0x0f, 0, reason: 'DNS lookup must succeed.');
              expect(packet[6] * 256 + packet[7], greaterThan(0));
            }
          } finally {
            timer.cancel();
            await listener.cancel();
            await replies.close();
          }
        } catch (error) {
          fail(
            'Live UDP check failed (${error.runtimeType}); private details omitted.',
          );
        } finally {
          client?.close();
          process?.kill();
          if (process != null) {
            await process.exitCode.timeout(
              const Duration(seconds: 3),
              onTimeout: () => -1,
            );
          }
          if (root != null) await root.delete(recursive: true);
          subscription.close();
        }
      },
      skip:
          !enabled ||
          !Platform.isWindows ||
          !fixture.existsSync() ||
          !executable.existsSync(),
      timeout: const Timeout(Duration(minutes: 1)),
    );
  }
}
