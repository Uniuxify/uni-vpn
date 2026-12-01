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

enum VpnSessionState { disconnected, connected, cleanupRequired }

abstract interface class ResumableVpnBackend implements VpnBackend {
  Future<VpnSessionState> restoreSession();
  Stream<void> get externalDisconnects;
  void detach();
}

class PreviewBackend implements VpnBackend {
  const PreviewBackend(this.message);

  final String message;

  @override
  Stream<String> get unexpectedExits => const Stream<String>.empty();

  @override
  Future<void> prepare() async {}

  @override
  Future<void> connect(
    Map<String, Object?> configuration, {
    Future<void> Function()? beforeNetworking,
  }) async => throw StateError(message);

  @override
  Future<void> disconnect() async {}
}

VpnBackend createBackend() => implementation.createBackend();
