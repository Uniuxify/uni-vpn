import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'xray_installer.dart';

Future<File> findXrayExecutable({String action = 'connecting'}) async {
  final configured = Platform.environment['UNI_VPN_XRAY_PATH'];
  if (configured != null) {
    final executable = File(configured);
    if (await executable.exists()) return executable;
  }
  if (await createXrayInstaller().isInstalled()) {
    final support = await getApplicationSupportDirectory();
    return File(
      '${support.path}${Platform.pathSeparator}xray${Platform.pathSeparator}$xrayVersion${Platform.pathSeparator}xray.exe',
    );
  }
  final executable = File(
    '${Directory.current.path}${Platform.pathSeparator}runtime${Platform.pathSeparator}xray${Platform.pathSeparator}$xrayVersion${Platform.pathSeparator}xray.exe',
  );
  if (!await executable.exists()) {
    throw StateError(
      'Xray is missing. Install the verified core in Settings before $action.',
    );
  }
  return executable;
}
