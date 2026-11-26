import 'backend_io.dart'
    if (dart.library.html) 'backend_web.dart'
    as implementation;

abstract interface class VpnBackend {
  Stream<String> get unexpectedExits;
  Future<void> prepare();

  /// Calls [beforeNetworking] after validation and before starting network traffic.
  Future<void> connect(
    Map<String, Object?> configuration, {
    Future<void> Function()? beforeNetworking,
  });
  Future<void> disconnect();
}

abstract interface class CancellableVpnBackend implements VpnBackend {
  void cancelStartup();
}

VpnBackend createBackend() => implementation.createBackend();
