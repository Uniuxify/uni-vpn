import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/repository_io.dart';
import 'package:uni_vpn_client/application/zapret_manager_io.dart';

void main() {
  test('Zapret keeps an older complete release available after an incomplete update', () async {
    final root = await Directory.systemTemp.createTemp(
      'uni-vpn-zapret-discovery-',
    );
    addTearDown(() => root.delete(recursive: true));
    final manager = WindowsZapretManager(supportDirectory: () async => root);

    Future<File> write(
      String version,
      String path, [
      String content = 'fixture',
    ]) async {
      final file = File('${root.path}/zapret/$version/$path');
      await file.parent.create(recursive: true);
      return file.writeAsString(content);
    }

    Future<void> release(
      String version, {
      bool missingDriver = false,
      bool missingGoogleList = false,
      bool invalidMarker = false,
    }) async {
      await write(
        version,
        '.verified-release',
        invalidMarker ? 'unverified' : '$version ${'0' * 64}',
      );
      final package = 'zapret-discord-youtube-$version';
      await write(version, '$package/general.bat');
      await write(version, '$package/bin/winws.exe');
      await write(version, '$package/bin/WinDivert.dll');
      if (!missingDriver) await write(version, '$package/bin/WinDivert64.sys');
      if (!missingGoogleList) {
        await write(version, '$package/lists/list-google.txt', 'youtube.com');
      }
    }

    expect(await manager.installedVersions(), isEmpty);
    await release('1.9.0');
    await release('1.10.0', missingDriver: true);
    await release('1.11.0', invalidMarker: true);
    await release('1.12.0', missingGoogleList: true);
    expect(await manager.installedVersions(), ['1.9.0']);
    expect(await manager.strategies('1.9.0'), ['general.bat']);
    expect(await manager.strategies('1.10.0'), isEmpty);
    expect(await manager.strategies('1.11.0'), isEmpty);
    expect(await manager.strategies('1.12.0'), isEmpty);

    await write('1.10.0', 'zapret-discord-youtube-1.10.0/bin/WinDivert64.sys');
    expect(await manager.installedVersions(), ['1.10.0', '1.9.0']);
    expect(await manager.strategies('1.10.0'), ['general.bat']);

    WindowsRepository repository() =>
        WindowsRepository(supportDirectory: () async => root);
    await repository().saveZapretVersion('1.10.0');
    await repository().saveZapretVersion('1.9.0');
    expect(await repository().loadZapretVersion(), '1.9.0');
  });
}
