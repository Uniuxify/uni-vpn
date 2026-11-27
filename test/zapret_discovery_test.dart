import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uni_vpn_client/application/process_shutdown_io.dart';
import 'package:uni_vpn_client/application/repository_io.dart';
import 'package:uni_vpn_client/application/zapret_manager_io.dart';
import 'package:uni_vpn_client/domain/zapret_plan.dart';
import 'package:uni_vpn_client/domain/zapret_release.dart';

void main() {
  test('Zapret retries cleanup of a locked test host list', () async {
    final root = await Directory.systemTemp.createTemp('uni-vpn-zapret-lock-');
    addTearDown(() => root.delete(recursive: true));
    final manager = WindowsZapretManager(supportDirectory: () async => root);
    final files = {
      '1.10.4/.verified-release': '1.10.4 291af673bd0238506f9548e0e94ca0abf244000f4c9a06960544fb01c5f97b34',
      '1.10.4/zapret-discord-youtube-1.10.4/general.bat': 'invalid strategy',
      '1.10.4/zapret-discord-youtube-1.10.4/bin/winws.exe': 'fixture',
      '1.10.4/zapret-discord-youtube-1.10.4/bin/WinDivert.dll': 'fixture',
      '1.10.4/zapret-discord-youtube-1.10.4/bin/WinDivert64.sys': 'fixture',
      '1.10.4/zapret-discord-youtube-1.10.4/lists/list-google.txt':
          'youtube.com',
      'selected-hosts.txt': 'old',
    };
    for (final entry in files.entries) {
      final file = File('${root.path}/zapret/${entry.key}');
      await file.parent.create(recursive: true);
      await file.writeAsString(entry.value);
    }
    final hostlist = File('${root.path}/zapret/selected-hosts.txt');
    final retryError = throwsA(
      isA<StateError>().having(
        (error) => error.message,
        'message',
        'Could not remove the temporary Zapret domain list.',
      ),
    );
    final holder = await Process.start(
      'powershell.exe',
      [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r'''
$ErrorActionPreference = 'Stop'
$handle = [IO.File]::Open($env:UNI_VPN_TEST_HOSTLIST, 'Open', 'Read', 'ReadWrite')
try {
    [Console]::WriteLine('locked')
    Start-Sleep -Seconds 60
} finally { $handle.Dispose() }
''',
      ],
      environment: {'UNI_VPN_TEST_HOSTLIST': hostlist.path},
    );
    addTearDown(() => stopOwnedProcess(holder, 'Test host list lock'));
    holder.stderr.drain<void>();
    expect(
      await holder.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 10)),
      'locked',
    );
    await expectLater(
      manager.start(
        const ZapretPlan(['example.com']),
        version: '1.10.4',
        strategy: 'general.bat',
      ),
      retryError,
    );
    expect(await hostlist.readAsString(), 'example.com\n');
    await expectLater(manager.stop(), retryError);
    await stopOwnedProcess(holder, 'Test host list lock');
    await manager.stop();
    expect(await hostlist.exists(), isFalse);
  }, skip: !Platform.isWindows);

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
    await release(pinnedZapretRelease.version);
    expect(await manager.strategies(pinnedZapretRelease.version), isEmpty);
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
