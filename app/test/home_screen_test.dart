import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:physsnap/models/app_settings.dart';
import 'package:physsnap/screens/home_screen.dart';
import 'package:physsnap/theme/manim_theme.dart';

Widget _wrapHome() {
  return MaterialApp(
    themeMode: ThemeMode.dark,
    darkTheme: ManimTheme.buildDarkTheme(),
    home: const HomeScreen(),
  );
}

void main() {
  testWidgets('HomeScreen renders brand and both entries', (tester) async {
    AppSettings.reset();
    await tester.pumpWidget(_wrapHome());

    expect(find.text('PhysSnap 拍物成真'), findsOneWidget);
    expect(find.text('拍题'), findsOneWidget);
    expect(find.text('仿真场景'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('拍题 entry opens placeholder sheet', (tester) async {
    AppSettings.reset();
    await tester.pumpWidget(_wrapHome());
    await tester.pumpAndSettle();

    await tester.tap(find.text('拍题'));
    await tester.pumpAndSettle();
    expect(find.text('拍题 · 功能规划中'), findsOneWidget);

    // Tap the barrier to dismiss, then confirm the sheet is gone.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('拍题 · 功能规划中'), findsNothing);
  });

  testWidgets('仿真场景 entry navigates to LabScreen', (tester) async {
    AppSettings.reset();
    await tester.pumpWidget(_wrapHome());
    await tester.pumpAndSettle();

    await tester.tap(find.text('仿真场景'));
    await tester.pump();
    // Flush the 3s backend health-check timer inside LabScreen.
    await tester.pump(const Duration(seconds: 6));
    // 'LIVE PHYSICS' is a LabScreen-only stage badge (HomeScreen shares the
    // 'PHYSICS STUDIO' brand subtitle, so it cannot be used as a marker).
    expect(find.text('LIVE PHYSICS'), findsOneWidget);

    // Pop back to release LabScreen's ticker, then flush residual timers.
    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('LIVE PHYSICS'), findsNothing);
  });
}
