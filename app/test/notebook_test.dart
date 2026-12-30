import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:physsnap/modules/home/home_screen.dart';
import 'package:physsnap/modules/lab_ui/lab_screen.dart';
import 'package:physsnap/modules/lab_ui/widgets/studio_navigation.dart';
import 'package:physsnap/modules/notebook/notebook_store.dart';
import 'package:physsnap/modules/simulation/simulation_port.dart';
import 'package:shared_preferences/shared_preferences.dart';
// The existing plugin exposes its async test seam through this interface.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';

final class _NotebookPreferences extends SharedPreferencesAsyncPlatform {
  final values = <String, String>{};
  bool failQuestionWrite = false;

  @override
  Future<Set<String>> getKeys(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) async => values.keys
      .where((key) => parameters.filter.allowList?.contains(key) ?? true)
      .toSet();

  @override
  Future<String?> getString(
    String key,
    SharedPreferencesOptions options,
  ) async => values[key];

  @override
  Future<void> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) async {
    if (failQuestionWrite && key.startsWith('notebook.question.')) {
      throw StateError('Test write failure');
    }
    values[key] = value;
  }

  @override
  Future<void> clear(
    ClearPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) async {
    values.removeWhere(
      (key, _) => parameters.filter.allowList?.contains(key) ?? true,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final preferences = _NotebookPreferences();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance = preferences;
    preferences.values.clear();
    preferences.failQuestionWrite = false;
  });

  test(
    'saved circuit states, copied images and corrupt records are independent',
    () async {
      final store = NotebookStore(SharedPreferencesAsync());
      final scene = buildDefaultPresetScenes().firstWhere(
        (scene) => scene.engine == 'circuit_js',
      );
      final engine = CircuitEngine(scene.circuitNetlist);
      final original = ExperimentConfig.capture(scene, engine);
      engine.updateVoltage('V1', 18);
      engine.updateResistance('R1', 120);
      engine.toggleSwitch('S1');
      final adjusted = ExperimentConfig.capture(scene, engine);
      final question = NotebookQuestion(
        title: '欧姆定律',
        hint: '原题题干',
        note: '漏看电阻',
        snapped: true,
        hasImage: true,
        experiments: [
          NotebookExperiment(config: original, name: '原始实验'),
          NotebookExperiment(config: adjusted, name: '调整电路'),
        ],
      );
      final photo = Uint8List.fromList([1, 2, 3]);
      await store.save(question, newImage: photo);
      final reopened = NotebookStore(SharedPreferencesAsync());
      final saved = (await reopened.read(question.id))!;
      expect(saved.experiments, hasLength(2));
      expect(saved.matching(adjusted)?.name, '调整电路');
      expect(
        saved.experiments.last.config.differences(saved.original),
        hasLength(3),
      );

      final replay = CircuitEngine(null);
      expect(saved.experiments.last.config.restoreCircuit(replay), isTrue);
      expect(replay.voltageSources.first.value, 18);
      expect(replay.resistors.first.value, 120);
      expect(replay.switches.first.isClosed, engine.switches.first.isClosed);
      expect(replay.currentHistory, isEmpty);
      expect(replay.elapsedTime, 0);

      final copy = NotebookQuestion(
        title: '电路复习',
        hint: saved.hint,
        note: '',
        snapped: true,
        hasImage: true,
        experiments: [NotebookExperiment(config: adjusted, name: '原始实验')],
      );
      preferences.failQuestionWrite = true;
      await expectLater(reopened.save(copy, newImage: photo), throwsStateError);
      expect(await reopened.image(copy.id), isNull);
      expect((await reopened.read(question.id))?.note, '漏看电阻');
      preferences.failQuestionWrite = false;
      await reopened.save(copy, newImage: photo);
      await reopened.delete(question.id);
      expect(await reopened.image(copy.id), photo);
      preferences.values.remove('notebook.image.${copy.id}');
      expect(await reopened.image(copy.id), isNull);
      expect((await reopened.read(copy.id))!.matching(adjusted), isNotNull);

      preferences.values['notebook.question.old'] = '{"version":0}';
      final list = await reopened.list();
      expect(list.questions.single.id, copy.id);
      expect(list.unreadable, 1);
      expect(preferences.values['notebook.question.old'], '{"version":0}');
    },
  );

  testWidgets(
    'manual save creates original and adjusted records and replays from zero',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
      await tester.pumpAndSettle();
      expect(find.text('保存实验，随时回来重做'), findsOneWidget);
      await tester.tap(find.text('仿真场景'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));

      final labTabs = tester
          .widget<StudioCategoryRail>(find.byType(StudioCategoryRail))
          .tabs
          .map((tab) => (tab.label, tab.number))
          .toList();
      expect(find.byType(StudioAppBar), findsOneWidget);

      await _adjustAngle(tester, 45);
      await tester.tap(find.byTooltip('加入错题实验本'));
      await tester.pumpAndSettle();
      expect(find.text('将保存 2 次实验'), findsOneWidget);
      await tester.tap(find.text('保存题目与实验'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('已关联错题实验本'));
      await tester.pumpAndSettle();
      expect(find.text('已保存此实验'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('已收录 1 道题 · 继续复习'), findsOneWidget);
      await tester.tap(find.text('错题实验本'));
      await tester.pumpAndSettle();
      final notebookTabs = tester
          .widget<StudioCategoryRail>(find.byType(StudioCategoryRail))
          .tabs;
      expect(notebookTabs.first.label, '全部');
      expect(notebookTabs.first.selected, isTrue);
      expect(
        notebookTabs.skip(1).map((tab) => (tab.label, tab.number)),
        labTabs,
      );
      expect(find.byType(StudioAppBar), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      await tester.tap(find.text('斜面物块受力与下滑实验'));
      await tester.pumpAndSettle();
      expect(find.text('我的实验 · 1'), findsOneWidget);
      await tester.ensureVisible(find.text('复现').last);
      await tester.tap(find.text('复现').last);
      await tester.pumpAndSettle();
      final engine = tester
          .widget<MechanicsCanvas>(find.byType(MechanicsCanvas))
          .engine;
      expect(engine.elapsedTime, 0);
      expect(
        engine.scene.controls
            .singleWhere((control) => control.id == 'ctrl_angle')
            .currentValue,
        45,
      );
      expect(find.text('开始'), findsOneWidget);

      await _adjustAngle(tester, 50);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('保存本次参数修改？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(
        engine.scene.controls
            .singleWhere((control) => control.id == 'ctrl_angle')
            .currentValue,
        50,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存为新实验'));
      await tester.pumpAndSettle();
      preferences.failQuestionWrite = true;
      await tester.tap(find.text('保存实验'));
      await tester.pumpAndSettle();
      expect(find.text('保存失败，请重试'), findsOneWidget);
      preferences.failQuestionWrite = false;
      await tester.tap(find.text('保存实验'));
      await tester.pumpAndSettle();
      expect(find.byType(LabScreen), findsNothing);
      expect(find.text('我的实验 · 2'), findsOneWidget);
    },
  );
  testWidgets(
    'small home refreshes after searchable, category-filtered deletion',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 650));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final config = ExperimentConfig(buildDefaultPresetScenes().first);
      await NotebookStore.instance.save(
        NotebookQuestion(
          title: '斜面复习',
          hint: '摩擦力如何变化',
          note: '',
          snapped: false,
          hasImage: false,
          experiments: [NotebookExperiment(config: config, name: '原始实验')],
        ),
      );

      await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('已收录 1 道题 · 继续复习'), findsOneWidget);
      await tester.tap(find.text('错题实验本'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '摩擦力');
      await tester.pumpAndSettle();
      expect(find.text('斜面复习'), findsOneWidget);
      final rail = find.descendant(
        of: find.byType(StudioCategoryRail),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(find.text('电路连接'), 180, scrollable: rail);
      await tester.pumpAndSettle();
      expect(find.text('电路连接').hitTestable(), findsOneWidget);
      await tester.scrollUntilVisible(find.text('全部'), -180, scrollable: rail);
      await tester.pumpAndSettle();
      await tester.tap(find.text('滑轮组'));
      await tester.pumpAndSettle();
      expect(find.text('没有符合条件的题目'), findsOneWidget);
      await tester.tap(find.text('清除筛选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('斜面复习'));
      await tester.pumpAndSettle();

      Future<void> openDelete() async {
        await tester.tap(find.byType(PopupMenuButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除整题'));
        await tester.pumpAndSettle();
      }

      await openDelete();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect((await NotebookStore.instance.list()).questions, hasLength(1));
      await openDelete();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('错题实验本 · 0'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('保存实验，随时回来重做'), findsOneWidget);
    },
  );
}

Future<void> _adjustAngle(WidgetTester tester, double angle) async {
  final label = find.text('斜面倾角');
  await tester.scrollUntilVisible(
    label,
    120,
    scrollable: find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    ),
  );
  final control = tester
      .element(label)
      .findAncestorWidgetOfExactType<Column>()!;
  control.children.whereType<Slider>().single.onChanged!(angle);
  await tester.pump();
}
