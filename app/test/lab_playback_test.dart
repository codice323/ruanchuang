import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:physsnap/modules/lab_ui/lab_screen.dart';
import 'package:physsnap/modules/simulation/simulation_port.dart';

Future<void> _pumpFrames(WidgetTester tester) async {
  for (var frame = 0; frame < 8; frame++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<Slider> _findSlider(WidgetTester tester, String label) async {
  final labelFinder = find.text(label);
  await tester.scrollUntilVisible(
    labelFinder,
    120,
    scrollable: find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    ),
  );
  final control = tester
      .element(labelFinder)
      .findAncestorWidgetOfExactType<Column>()!;
  return control.children.whereType<Slider>().single;
}

void main() {
  testWidgets(
    'mechanics waits for start after entry, parameter edits and scene changes',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: LabScreen()));
      await tester.pump(const Duration(seconds: 4));
      final engine = tester
          .widget<MechanicsCanvas>(find.byType(MechanicsCanvas))
          .engine;
      final start = find.text('开始');

      expect(start, findsOneWidget);
      expect(find.text('0.0 s'), findsOneWidget);
      expect(engine.elapsedTime, 0);

      await tester.tap(start);
      await _pumpFrames(tester);
      expect(engine.elapsedTime, greaterThan(0));
      expect(find.text('暂停'), findsOneWidget);
      await tester.tap(find.text('锁对照'));
      await tester.pump();
      expect(engine.ghostBaseline?.speedHistory, isNotEmpty);

      final angle = await _findSlider(tester, '斜面倾角');
      angle.onChanged!(45);
      await _pumpFrames(tester);
      expect(
        engine.scene.controls
            .singleWhere((c) => c.id == 'ctrl_angle')
            .currentValue,
        45,
      );
      expect(engine.elapsedTime, 0);
      expect(start, findsOneWidget);
      expect(find.text('清对照'), findsOneWidget);
      expect(engine.ghostBaseline?.speedHistory, isNotEmpty);

      await tester.tap(start);
      await _pumpFrames(tester);
      expect(engine.elapsedTime, greaterThan(0));

      await tester.tap(find.text('滑轮组'));
      await _pumpFrames(tester);
      expect(engine.scene.category, 'pulley');
      expect(engine.elapsedTime, 0);
      expect(engine.ghostBaseline, isNull);
      expect(start, findsOneWidget);
    },
  );

  testWidgets('circuit parameter edits pause the clock and current animation', (
    tester,
  ) async {
    final scene = buildDefaultPresetScenes().firstWhere(
      (scene) => scene.engine == 'circuit_js',
    );
    await tester.pumpWidget(MaterialApp(home: LabScreen(initialScene: scene)));
    await tester.pump(const Duration(seconds: 4));
    final canvas = tester.widget<CircuitCanvas>(find.byType(CircuitCanvas));
    final engine = canvas.engine;
    final start = find.text('开始');

    expect(start, findsOneWidget);
    expect(find.text('t = 0.0 s'), findsOneWidget);
    expect(engine.elapsedTime, 0);

    await tester.tap(start);
    await _pumpFrames(tester);
    final voltage = await _findSlider(tester, '电源 V1 电压');
    final timeAtEdit = engine.elapsedTime;
    final phaseAtEdit = engine.electronPhase;
    voltage.onChanged!(18);
    await _pumpFrames(tester);
    expect(engine.voltageSources.first.value, 18);
    expect(engine.elapsedTime, timeAtEdit);
    expect(engine.electronPhase, phaseAtEdit);
    expect(start, findsOneWidget);

    await tester.tap(start);
    await _pumpFrames(tester);
    final resistance = await _findSlider(tester, '电阻 R1 阻值');
    final timeAtResistanceEdit = engine.elapsedTime;
    expect(timeAtResistanceEdit, greaterThan(timeAtEdit));
    resistance.onChanged!(120);
    await _pumpFrames(tester);
    expect(engine.resistors.first.value, 120);
    expect(engine.elapsedTime, timeAtResistanceEdit);
    expect(start, findsOneWidget);

    await tester.tap(start);
    await _pumpFrames(tester);
    final timeAtSwitch = engine.elapsedTime;
    final wasClosed = engine.switches.first.isClosed;
    canvas.onSwitchToggled(engine.switches.first.id);
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(engine.switches.first.isClosed, !wasClosed);
    expect(engine.elapsedTime, timeAtSwitch);
    expect(start, findsOneWidget);
  });
}
