import 'backend.dart';

class PreviewBackend implements VpnBackend {
  @override
  Future<void> connect(
    Map<String, Object?> configuration, {
    required bool usesZapret,
  }) async {
    throw StateError(
      'VPN connection is available in the Windows application, not the web preview.',
    );
  }

  @override
  Future<void> disconnect() async {}
}

VpnBackend createBackend() => PreviewBackend();
