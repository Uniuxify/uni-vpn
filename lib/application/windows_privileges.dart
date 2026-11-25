import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('uni_vpn/windows_privileges');

Future<void> verifyWindowsNetworkPrivileges() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
  final bool? elevated;
  try {
    elevated = await _channel.invokeMethod<bool>('isElevated');
  } on PlatformException {
    throw StateError('Could not verify Windows administrator rights.');
  } on MissingPluginException {
    throw StateError('Could not verify Windows administrator rights.');
  }
  if (elevated == null) {
    throw StateError('Could not verify Windows administrator rights.');
  }
  if (!elevated) {
    throw StateError(
      'Close Uni VPN and reopen it with Run as administrator to start networking.',
    );
  }
}
