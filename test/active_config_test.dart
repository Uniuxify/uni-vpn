import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/active_config_file.dart';

void main() {
  test(
    'temporary Xray configuration can be written and removed twice',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'uni-vpn-config-',
      );
      final file = File(
        '${directory.path}${Platform.pathSeparator}active-config.json',
      );
      final config = ActiveConfigFile(file);
      try {
        await config.write('private-test-content');
        expect(await file.readAsString(), 'private-test-content');
        await config.removeStale();
        await config.removeStale();
        expect(await file.exists(), isFalse);
      } finally {
        if (await file.exists()) await file.delete();
        await directory.delete();
      }
    },
  );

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
