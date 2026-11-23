import 'xray_installer_io.dart'
    if (dart.library.html) 'xray_installer_web.dart'
    as implementation;

const xrayVersion = 'v26.10.31';
const xrayArchiveSha256 =
    '2e04a9995a6f2ad1b28c0bb25c708ecb2695e43a1c9c7889c4b6ac2b48cf7a6a';

abstract interface class XrayInstaller {
  Future<bool> isInstalled();
  Future<void> install();
}

XrayInstaller createXrayInstaller() => implementation.createXrayInstaller();

class MemoryXrayInstaller implements XrayInstaller {
  bool installed = false;
  int installCount = 0;

  @override
  Future<bool> isInstalled() async => installed;

  @override
  Future<void> install() async {
    installCount++;
    installed = true;
  }
}
