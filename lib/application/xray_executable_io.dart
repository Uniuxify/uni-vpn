import 'dart:io';

import 'xray_installer_io.dart';

typedef XrayCoreSelection = ({File executable, bool comparison});

Future<File> findXrayExecutable({
  String action = 'connecting',
  Future<Directory> Function()? supportDirectory,
  Map<String, String>? environment,
}) async => (await selectXrayCore(
  action: action,
  supportDirectory: supportDirectory,
  environment: environment,
)).executable;

Future<XrayCoreSelection> selectXrayCore({
  String action = 'connecting',
  Future<Directory> Function()? supportDirectory,
  Map<String, String>? environment,
}) async {
  final configured = (environment ?? Platform.environment)['UNI_VPN_XRAY_PATH'];
  if (configured != null) {
    final executable = File(configured);
    if (!executable.isAbsolute || !await executable.exists()) {
      throw StateError(
        'UNI_VPN_XRAY_PATH must name an existing absolute file.',
      );
    }
    return (executable: executable, comparison: true);
  }
  final installed = await WindowsXrayInstaller(
    supportDirectory: supportDirectory,
  ).verifiedExecutable();
  if (installed != null) return (executable: installed, comparison: false);
  throw StateError(
    'Xray is missing. Install the verified core in Settings before $action.',
  );
}
