import 'package:material_ui/material_ui.dart';

import 'screens/lab_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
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
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0284C7),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF090E1A),
        sliderTheme: const SliderThemeData(
          trackHeight: 3.5,
          thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
          overlayShape: RoundSliderOverlayShape(overlayRadius: 15),
        ),
      ),
      home: const LabScreen(),
    );
  }
}
