import 'package:material_ui/material_ui.dart';

import 'core/models/app_settings.dart';
import 'core/theme/manim_theme.dart';
import 'modules/home/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppSettings.load();
  runApp(const PhysSnapApp());
}

class PhysSnapApp extends StatelessWidget {
  const PhysSnapApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PhysSnap 拍物成真',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ManimTheme.buildDarkTheme(),
      home: const HomeScreen(),
    );
  }
}
