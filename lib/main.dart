import 'package:material_ui/material_ui.dart';

import 'application/app_controller.dart';
import 'application/backend.dart';
import 'application/repository.dart';
import 'application/windows_privileges.dart';
import 'ui/app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = AppController(
    repository: createRepository(),
    backend: createBackend(),
    verifyNetworkPrivileges: verifyWindowsNetworkPrivileges,
    includeStandardRouting: true,
  );
  try {
    await controller.initialize();
  } catch (error) {
    controller.error = error.toString();
    controller.status = ConnectionStatus.error;
  }
  runApp(UniVpnApp(controller: controller));
}
