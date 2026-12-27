import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:physsnap/models/app_settings.dart';
import 'package:physsnap/screens/home_screen.dart';
import 'package:physsnap/services/api_service.dart';
import 'package:physsnap/theme/manim_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrapHome() {
  return MaterialApp(
    themeMode: ThemeMode.dark,
    darkTheme: ManimTheme.buildDarkTheme(),
    home: const HomeScreen(),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('AppSettings persists across save and reload', () async {
    AppSettings.reset();
    AppSettings.modelName = 'qwen-flash';
    AppSettings.backendUrl = 'http://10.0.2.2:9000';
    await AppSettings.persist();

    // Simulate a fresh process: in-memory values drift, then load() restores.
    AppSettings.modelName = 'changed';
    AppSettings.backendUrl = 'http://changed';
    await AppSettings.load();
    expect(AppSettings.modelName, 'qwen-flash');
    expect(AppSettings.backendUrl, 'http://10.0.2.2:9000');
  });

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

  testWidgets('settings fields prefilled and save persists to storage',
      (tester) async {
    AppSettings.reset();
    await tester.pumpWidget(_wrapHome());
    await tester.pumpAndSettle();

    // Prefilled defaults are visible in the fields.
    expect(find.text(AppSettings.backendUrl), findsWidgets);
    expect(find.text('qwen3-vl-plus'), findsWidgets);

    await tester.ensureVisible(find.byKey(const Key('save_settings_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('model_name_field')), 'qwen-flash');
    await tester.tap(find.byKey(const Key('save_settings_button')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));

    expect(AppSettings.modelName, 'qwen-flash');
    expect(find.text('设置已保存'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('physsnap.model_name'), 'qwen-flash');
  });

  testWidgets('empty backend url falls back to default on save',
      (tester) async {
    AppSettings.reset();
    await tester.pumpWidget(_wrapHome());
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('save_settings_button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('backend_url_field')), '');
    await tester.tap(find.byKey(const Key('save_settings_button')));
    await tester.pump();

    expect(AppSettings.backendUrl, PhysSnapApiService.defaultBaseUrl());
    await tester.pump(const Duration(seconds: 3));
  });
}
