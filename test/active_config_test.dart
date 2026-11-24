import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/active_config_file.dart';

void main() {
  test(
    'temporary Xray configuration is removed after successful startup',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'uni-vpn-config-',
      );
      final file = File(
        '${directory.path}${Platform.pathSeparator}active-config.json',
      );
      final config = ActiveConfigFile(file);
      try {
        final result = await config.use('private-test-content', (path) async {
          expect(path, file.path);
          expect(await file.readAsString(), 'private-test-content');
          return 42;
        });
        expect(result, 42);
        expect(await file.exists(), isFalse);
      } finally {
        if (await file.exists()) await file.delete();
        await directory.delete();
      }
    },
  );

  test('temporary configuration is removed on startup failure', () async {
    final directory = await Directory.systemTemp.createTemp('uni-vpn-config-');
    final file = File(
      '${directory.path}${Platform.pathSeparator}active-config.json',
    );
    final config = ActiveConfigFile(file);
    try {
      await expectLater(
        config.use<void>('private-test-content', (_) async {
          throw StateError('startup failed');
        }),
        throwsStateError,
      );
      expect(await file.exists(), isFalse);
    } finally {
      if (await file.exists()) await file.delete();
      await directory.delete();
    }
  });

  test('stale configuration is removed when the app opens again', () async {
    final directory = await Directory.systemTemp.createTemp('uni-vpn-config-');
    final file = File(
      '${directory.path}${Platform.pathSeparator}active-config.json',
    );
    final config = ActiveConfigFile(file);
    try {
      await file.writeAsString('left by a crash');
      await config.removeStale();
      expect(await file.exists(), isFalse);
    } finally {
      if (await file.exists()) await file.delete();
      await directory.delete();
    }
  });
}
