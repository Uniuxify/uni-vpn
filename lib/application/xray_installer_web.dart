import 'xray_installer.dart';

class PreviewXrayInstaller implements XrayInstaller {
  @override
  Future<bool> isInstalled() async => false;

  @override
  Future<void> install() async {
    throw StateError('Xray installation is available on Windows only.');
  }
}

XrayInstaller createXrayInstaller() => PreviewXrayInstaller();
