import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/android_backend.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/android_tunnel');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('Android consent denial cannot start the native service', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'validate' => true,
        'consent' => false,
        _ => null,
      };
    });
    final backend = AndroidVpnBackend(channel: channel);
    addTearDown(backend.detach);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await expectLater(backend.connect({}), throwsStateError);
    expect(calls, ['validate', 'consent']);
  });

  test('cancelled Android startup requests cleanup without connecting', () async {
    var state = 'idle';
    final started = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'validate':
        case 'consent':
          return true;
        case 'start':
          state = 'starting';
          started.complete();
        case 'stop':
          state = 'idle';
        case 'status':
          return {'state': state};
      }
      return null;
    });
    final backend = AndroidVpnBackend(
      channel: channel,
      pollInterval: const Duration(milliseconds: 5),
    );
    addTearDown(backend.detach);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final connection = expectLater(backend.connect({}), throwsStateError);
    await started.future;
    backend.cancelStartup();
    await connection.timeout(const Duration(seconds: 2));
    expect(state, 'starting');
    await backend.disconnect();
    expect(state, 'idle');
  });
}
