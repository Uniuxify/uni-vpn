import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'xray_installer.dart';
import 'installer_process_io.dart';

class WindowsXrayInstaller implements XrayInstaller {
  // Extracted from the archive identified by xrayArchiveSha256.
  static const _fileHashes = {
    'xray.exe':
        'd5b558191cccb1e92a5772b68b8cab67717b26f634b0f15153215f65ae982a7e',
    'wintun.dll':
        'e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce',
    'geoip.dat':
        'ce90dc02a81528109c99d769e1f8fe3071ded6b02a574f31e62d8f4eee312563',
    'geosite.dat':
        '9ee94acb06e2f795831fb1589c0dc7af9242b0fb8d9196afd981b915b1097ed3',
  };

  WindowsXrayInstaller({
    InstallerProcessRunner? processRunner,
    Future<Directory> Function()? supportDirectory,
    Directory? bundledRoot,
  }) : _processRunner = processRunner ?? InstallerProcessRunner(),
       _supportDirectory = supportDirectory ?? getApplicationSupportDirectory,
       _bundledRoot = bundledRoot ?? Directory(
         '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}xray',
       );
  final InstallerProcessRunner _processRunner;
  final Future<Directory> Function() _supportDirectory;
  final Directory _bundledRoot;
  Future<Directory> get _root async {
    final support = await _supportDirectory();
    return Directory('${support.path}${Platform.pathSeparator}xray');
  }

  @override
  Future<bool> isInstalled() async => await verifiedExecutable() != null;

  Future<File?> verifiedExecutable() async {
    return await _verify(_bundledRoot, requireMarker: false) ??
        await _verify(await _root, requireMarker: true);
  }

  Future<File?> _verify(Directory root, {required bool requireMarker}) async {
    final version = Directory(
      '${root.path}${Platform.pathSeparator}$xrayVersion',
    );
    final marker = File(
      '${version.path}${Platform.pathSeparator}.verified-release',
    );
    try {
      if (requireMarker) {
        final markerText = await marker.readAsString();
        if (markerText.trim() != '$xrayVersion $xrayArchiveSha256') return null;
      }
      for (final entry in _fileHashes.entries) {
        final file = File(
          '${version.path}${Platform.pathSeparator}${entry.key}',
        );
        if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file) {
          return null;
        }
        final digest = await sha256.bind(file.openRead()).first;
        if (digest.toString() != entry.value) return null;
      }
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
    return File('${version.path}${Platform.pathSeparator}xray.exe');
  }

  @override
  Future<void> install() async {
    if (!Platform.isWindows) {
      throw StateError('Xray installation requires Windows.');
    }
    final needsRepair = !await isInstalled();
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
        if (needsRepair) '-Repair',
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
