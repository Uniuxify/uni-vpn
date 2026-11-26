import 'backend.dart';

class PreviewBackend implements VpnBackend {
  @override
  Stream<String> get unexpectedExits => const Stream<String>.empty();

  @override
  Future<void> prepare() async {}

  @override
  Future<void> connect(
    Map<String, Object?> configuration, {
    Future<void> Function()? beforeNetworking,
  }) async {
    throw StateError(
      'VPN connection is available in the Windows application, not the web preview.',
    );
  }

  @override
  Future<void> disconnect() async {}
}

VpnBackend createBackend() => PreviewBackend();
