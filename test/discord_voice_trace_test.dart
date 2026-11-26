import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Discord trace preserves timed voice phases without raw log data',
    () async {
      final logs = await Directory.systemTemp.createTemp(
        'uni-vpn-discord-trace-',
      );
      addTearDown(() => logs.delete(recursive: true));
      await File.fromUri(logs.uri.resolve('renderer_js.old.log'))
          .writeAsString('''
[2020-01-01 12:00:00.000] [RTCConnection(x)] Disconnected from RTC server with code: 4006: old attempt
[2020-01-01 12:01:00.000] [RTCConnection(x)] Connecting to RTC server voice.example:2087 session=private-session
[2020-01-01 12:01:00.500] [RTCConnection(x)] Disconnected from RTC server with code: 4006: private-reason
''');
      await File.fromUri(logs.uri.resolve('renderer_js.log')).writeAsString('''
[2020-01-01 12:01:01.000] [GatewaySocket] Disconnected from RTC server with code: 4004: unrelated
[2020-01-01 12:01:02.000] [RTCConnection(x)] Connecting to RTC server voice.example:2087
[2020-01-01 12:01:02.100] [RTCConnection(x)] Disconnected from RTC server with code: undefined: error connecting to websocket wss://voice.example/?token=private-token
[2020-01-01 12:01:03.000] [RTCConnection(x)] Connecting to RTC server voice.example:2087
[2020-01-01 12:01:03.400] [RTCConnection(x)] Connected to RTC server
[2020-01-01 12:01:03.700] [RTCConnection(x)] RTC connected to media server: 192.0.2.1:44444
[2020-01-01 12:01:03.700] [RTCConnection(x)] Sending UDP packets to RTC server [192.0.2.1]
[2020-01-01 12:01:03.750] [RTCConnection(x)] RTC connection state: RTC_CONNECTING => RTC_CONNECTED
[2020-01-01 12:01:04.000] [RTCConnection(x)] RTC connection state: RTC_CONNECTED => RTC_DISCONNECTED
[2020-01-01 12:02:00.000] [RTCConnection(x)] Connecting to RTC server voice.example:2087
''');

      final trace = await Process.run('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-File',
        File('scripts/trace-discord-voice.ps1').absolute.path,
        '-Since',
        '2020-01-01T12:00:30',
        '-Until',
        '2020-01-01T12:01:30',
        '-LogDirectory',
        logs.path,
      ]);

      expect(trace.exitCode, 0, reason: trace.stderr.toString());
      expect(trace.stderr, isEmpty);
      expect((trace.stdout as String).trim().split(RegExp(r'\r?\n')), [
        '2020-01-01 12:01:00.000  Voice server connection requested',
        '2020-01-01 12:01:00.500  Voice WebSocket closed (4006)',
        '2020-01-01 12:01:02.000  Voice server connection requested',
        '2020-01-01 12:01:02.100  Voice WebSocket error',
        '2020-01-01 12:01:03.000  Voice server connection requested',
        '2020-01-01 12:01:03.400  RTC server reported connected',
        '2020-01-01 12:01:03.700  Media server reported connected',
        '2020-01-01 12:01:03.700  Discord logged sending voice UDP',
        '2020-01-01 12:01:03.750  Discord reached RTC_CONNECTED',
        '2020-01-01 12:01:04.000  Discord reached RTC_DISCONNECTED',
      ]);
    },
    skip: !Platform.isWindows,
  );
}
