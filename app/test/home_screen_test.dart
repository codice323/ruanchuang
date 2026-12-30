import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:physsnap/core/models/app_settings.dart';
import 'package:physsnap/core/services/api_service.dart';
import 'package:physsnap/core/theme/manim_theme.dart';
import 'package:physsnap/modules/home/home_screen.dart';
import 'package:physsnap/modules/lab_ui/lab_screen.dart';
import 'package:physsnap/modules/simulation/presets/preset_scenes.dart';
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

  testWidgets('拍题 entry opens full snap flow and lands on LabScreen',
      (tester) async {
    AppSettings.reset();
    await tester.pumpWidget(_wrapHome());
    await tester.pumpAndSettle();

    await tester.tap(find.text('拍题'));
    await tester.pumpAndSettle();
    // The real SnapProblemSheet replaced the prototype placeholder.
    expect(find.text('拍题物理建模'), findsOneWidget);
    expect(find.text('拍题 · 功能规划中'), findsNothing);

    // Pulley hint -> offline fallback resolves the pulley preset
    // (test-network returns 400). The result requires explicit confirmation.
    await tester.enterText(
      find.widgetWithText(
          TextField, '题目文字描述 / 补充条件（可选）'),
      '轻质绳跨过定滑轮，两端分别挂 2kg 和 3kg 的物块',
    );
    await tester.ensureVisible(find.text('生成可交互物理仿真'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('生成可交互物理仿真'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('确认识别结果'), findsOneWidget);
    expect(find.textContaining('离线模板，请核对参数'), findsOneWidget);
    expect(find.byType(LabScreen), findsNothing);
    expect(find.text('定滑轮双物块连接体实验'), findsOneWidget);

    await tester.tap(find.text('进入实验'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.byType(LabScreen), findsOneWidget);
    expect(find.text('开始'), findsOneWidget);
    expect(find.text('0.0 s'), findsOneWidget);
    expect(find.text('定滑轮双物块连接体实验'), findsOneWidget);

    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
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

  testWidgets('LabScreen loads circuit netlist from initialScene',
      (tester) async {
    AppSettings.reset();
    final base = buildDefaultPresetScenes()
        .firstWhere((s) => s.engine == 'circuit_js');
    final custom = base.copyWith(
      circuitNetlist: '\$ 1 0\n'
          'v 160 320 160 160 0 0 40 12 0 0 0.5\n'
          's 160 160 288 160 0 0 0\n'
          'r 288 160 416 160 0 50\n'
          'w 416 160 416 320 0\n'
          'w 416 320 160 320 0',
    );
    await tester.pumpWidget(MaterialApp(
      themeMode: ThemeMode.dark,
      darkTheme: ManimTheme.buildDarkTheme(),
      home: LabScreen(initialScene: custom),
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    // 12V over 50Ω -> 240.0 mA. The engine's built-in default netlist
    // (100Ω + 200Ω) would read 40.0 mA instead.
    expect(find.text('240.0 mA'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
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
