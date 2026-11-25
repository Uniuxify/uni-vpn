import 'backend_io.dart'
    if (dart.library.html) 'backend_web.dart'
    as implementation;

abstract interface class VpnBackend {
  Stream<String> get unexpectedExits;
  Future<void> prepare();
  Future<void> connect(Map<String, Object?> configuration);
  Future<void> disconnect();
}

abstract interface class CancellableVpnBackend implements VpnBackend {
  void cancelStartup();
}

VpnBackend createBackend() => implementation.createBackend();
