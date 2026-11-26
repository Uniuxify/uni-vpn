import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'xray_installer.dart';
import 'installer_process_io.dart';

class WindowsXrayInstaller implements XrayInstaller {
  WindowsXrayInstaller({
    InstallerProcessRunner? processRunner,
    Future<Directory> Function()? supportDirectory,
  }) : _processRunner = processRunner ?? InstallerProcessRunner(),
       _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;
  final InstallerProcessRunner _processRunner;
  final Future<Directory> Function() _supportDirectory;
  Future<Directory> get _root async {
    final support = await _supportDirectory();
    return Directory('${support.path}${Platform.pathSeparator}xray');
  }

  @override
  Future<bool> isInstalled() async => await verifiedExecutable() != null;

  Future<File?> verifiedExecutable() async {
    final root = await _root;
    final version = Directory(
      '${root.path}${Platform.pathSeparator}$xrayVersion',
    );
    final marker = File(
      '${version.path}${Platform.pathSeparator}.verified-release',
    );
    final String markerText;
    try {
      markerText = await marker.readAsString();
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
    if (markerText.trim() != '$xrayVersion $xrayArchiveSha256') {
      return null;
    }
    for (final name in ['xray.exe', 'wintun.dll', 'geoip.dat', 'geosite.dat']) {
      if (!await File('${version.path}${Platform.pathSeparator}$name')
          .exists()) {
        return null;
      }
    }
    return File('${version.path}${Platform.pathSeparator}xray.exe');
  }

  @override
  Future<void> install() async {
    if (!Platform.isWindows) {
      throw StateError('Xray installation requires Windows.');
    }
    final root = await _root;
    await root.create(recursive: true);
    final support = await _supportDirectory();
    final script = File(
      '${support.path}${Platform.pathSeparator}install-xray.ps1',
    );
    final exitCode = await _processRunner.run(
      'Xray',
      'powershell.exe',
      [
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        script.path,
        '-DestinationRoot',
        root.path,
      ],
      prepare: () async {
        await script.writeAsString(
          await rootBundle.loadString('scripts/install-xray.ps1'),
          flush: true,
        );
      },
      cleanup: () async {
        if (await script.exists()) await script.delete();
      },
    );
    if (exitCode != 0 || !await isInstalled()) {
      throw StateError('Xray download or checksum validation failed.');
    }
  }
}

XrayInstaller createXrayInstaller() => WindowsXrayInstaller();
