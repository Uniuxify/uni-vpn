import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'xray_installer.dart';

class WindowsXrayInstaller implements XrayInstaller {
  Future<Directory> get _root async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}${Platform.pathSeparator}xray');
  }

  @override
  Future<bool> isInstalled() async {
    final root = await _root;
    final version = Directory(
      '${root.path}${Platform.pathSeparator}$xrayVersion',
    );
    final marker = File(
      '${version.path}${Platform.pathSeparator}.verified-release',
    );
    if (!await marker.exists() ||
        (await marker.readAsString()).trim() !=
            '$xrayVersion $xrayArchiveSha256') {
      return false;
    }
    for (final name in ['xray.exe', 'geoip.dat', 'geosite.dat']) {
      if (!await File('${version.path}${Platform.pathSeparator}$name')
          .exists()) {
        return false;
      }
    }
    return true;
  }

  @override
  Future<void> install() async {
    if (!Platform.isWindows) {
      throw StateError('Xray installation requires Windows.');
    }
    final root = await _root;
    await root.create(recursive: true);
    final support = await getApplicationSupportDirectory();
    final script = File(
      '${support.path}${Platform.pathSeparator}install-xray.ps1',
    );
    await script.writeAsString(
      await rootBundle.loadString('scripts/install-xray.ps1'),
      flush: true,
    );
    try {
      final result = await Process.run('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        script.path,
        '-DestinationRoot',
        root.path,
      ]).timeout(const Duration(minutes: 3));
      if (result.exitCode != 0 || !await isInstalled()) {
        throw StateError('Xray download or checksum validation failed.');
      }
    } finally {
      if (await script.exists()) await script.delete();
    }
  }
}

XrayInstaller createXrayInstaller() => WindowsXrayInstaller();
