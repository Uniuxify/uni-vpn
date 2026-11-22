import 'backend_io.dart'
    if (dart.library.html) 'backend_web.dart'
    as implementation;

abstract interface class VpnBackend {
  Future<void> connect(
    Map<String, Object?> configuration, {
    required bool usesZapret,
  });
  Future<void> disconnect();
}

VpnBackend createBackend() => implementation.createBackend();
