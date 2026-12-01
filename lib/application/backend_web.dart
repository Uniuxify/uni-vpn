import 'backend.dart';

VpnBackend createBackend() => const PreviewBackend(
  'VPN connection is available in the Windows application, not the web preview.',
);
