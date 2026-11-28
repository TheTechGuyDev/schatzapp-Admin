import 'package:material_ui/material_ui.dart';

import 'core/router.dart';
import 'core/session.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AdminSession.start();
  runApp(const SchatzAdminApp());
}

class SchatzAdminApp extends StatelessWidget {
  const SchatzAdminApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'SchatzApp Admin',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      routerConfig: appRouter,
    );
  }
}
