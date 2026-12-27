import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:physsnap/data/preset_scenes.dart';
import 'package:physsnap/engine/circuit_engine.dart';
import 'package:physsnap/engine/mechanics_engine.dart';
import 'package:physsnap/main.dart';

void main() {
  test('MechanicsEngine steps all 5 mechanics presets smoothly', () {
    final presets = buildDefaultPresetScenes()
        .where((s) => s.engine == 'mechanics_2d')
        .toList();
    expect(presets.length, 5);

    for (final scene in presets) {
      final engine = MechanicsEngine(scene);
      for (var i = 0; i < 60; i++) {
        engine.step(1.0 / 60.0);
      }
      final snapshots = engine.getBodySnapshots();
      expect(snapshots, isNotEmpty);
      expect(engine.elapsedTime, greaterThan(0.9));
      expect(engine.theoreticalHint, isNotNull);
    }
  });

  test('Inclined plane stays on slope even at 60 degrees', () {
    final scene = buildDefaultPresetScenes()
        .firstWhere((s) => s.category == 'inclined_plane');
    final engine = MechanicsEngine(scene);
    final angleCtrl = scene.controls.firstWhere((c) => c.property == 'angle_deg');
    engine.applyControl(angleCtrl, 60.0);

    final initialBlock = engine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'block_a');
    // Must stay comfortably inside visible vertical bounds (not flying off-screen)
    expect(initialBlock.position.y, inInclusiveRange(-1.5, 3.2));

    for (var i = 0; i < 20; i++) {
      engine.step(1.0 / 60.0);
    }
    final movedBlock = engine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'block_a');
    expect(movedBlock.velocity.x, greaterThan(0.5));
    expect(movedBlock.velocity.y, lessThan(-0.5));
  });

  test('Pulley blocks move vertically without sideways pendulum swing', () {
    final scene = buildDefaultPresetScenes()
        .firstWhere((s) => s.category == 'pulley');
    final engine = MechanicsEngine(scene);

    for (var i = 0; i < 45; i++) {
      engine.step(1.0 / 60.0);
    }
    final snaps = engine.getBodySnapshots();
    final a = snaps.firstWhere((b) => b.spec.id == 'block_a');
    final b = snaps.firstWhere((b) => b.spec.id == 'block_b');

    expect(a.position.x, closeTo(-0.75, 0.05));
    expect(b.position.x, closeTo(0.75, 0.05));
    // m_B (3kg) > m_A (2kg) -> A rises, B falls
    expect(a.velocity.y, greaterThan(0.5));
    expect(b.velocity.y, lessThan(-0.5));
  });

  test('Collision conserves 1D horizontal momentum without vertical bouncing', () {
    final scene = buildDefaultPresetScenes()
        .firstWhere((s) => s.category == 'collision');
    final engine = MechanicsEngine(scene);
    const initialMomentum = 2.0 * 5.0; // m_A * v_A = 10 kg·m/s

    // Step past collision (~0.52s) but before hitting right wall
    for (var i = 0; i < 45; i++) {
      engine.step(1.0 / 60.0);
    }
    final snaps = engine.getBodySnapshots();
    final a = snaps.firstWhere((b) => b.spec.id == 'ball_a');
    final b = snaps.firstWhere((b) => b.spec.id == 'ball_b');

    expect(a.velocity.y.abs(), lessThan(0.15));
    expect(b.velocity.y.abs(), lessThan(0.15));
    final momentumAfter = 2.0 * a.velocity.x + 3.0 * b.velocity.x;
    expect(momentumAfter, closeTo(initialMomentum, 0.35));
    expect(b.velocity.x, greaterThan(3.0));
  });

  test('Pendulum length control updates rope length and bob distance cleanly', () {
    final scene = buildDefaultPresetScenes()
        .firstWhere((s) => s.category == 'pendulum');
    final engine = MechanicsEngine(scene);
    final lengthCtrl = scene.controls.firstWhere((c) => c.property == 'length');
    final desc = engine.applyControl(lengthCtrl, 1.8, oldValueOverride: 2.5);

    expect(desc, contains('2.50m'));
    expect(desc, contains('1.80m'));

    final snaps = engine.getBodySnapshots();
    final ceiling = snaps.firstWhere((b) => b.spec.id == 'ceiling');
    final bob = snaps.firstWhere((b) => b.spec.id == 'bob');
    final dist = math.sqrt(
      math.pow(bob.position.x - ceiling.position.x, 2) +
          math.pow(bob.position.y - ceiling.position.y, 2),
    );
    expect(dist, closeTo(1.8, 0.05));
  });

  test('CircuitEngine solves Ohm law for default series circuit', () {
    final circuitScene = buildDefaultPresetScenes()
        .firstWhere((s) => s.engine == 'circuit_js');
    final engine = CircuitEngine(circuitScene.circuitNetlist);

    // 12V / (100Ω + 200Ω) = 0.04 A = 40 mA
    expect(engine.totalVoltageV, closeTo(12.0, 0.01));
    expect(engine.totalCurrentA, closeTo(0.04, 0.001));
    expect(engine.totalPowerW, closeTo(0.48, 0.01));

    // Toggle switch open -> current drops to 0
    engine.toggleSwitch('S1');
    expect(engine.totalCurrentA, closeTo(0.0, 1e-4));
  });

  testWidgets('PhysSnapApp opens on HomeScreen and lab is reachable',
      (tester) async {
    await tester.pumpWidget(const PhysSnapApp());
    await tester.pump(const Duration(milliseconds: 50));

    // Launch screen shows first with both entries.
    expect(find.text('PhysSnap 拍物成真'), findsOneWidget);
    expect(find.text('拍题'), findsOneWidget);
    expect(find.text('仿真场景'), findsOneWidget);

    // The lab screen is reachable via the 仿真场景 entry card.
    await tester.pumpAndSettle();
    await tester.tap(find.text('仿真场景'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('斜面受力'), findsOneWidget);
    expect(find.text('电路连接'), findsOneWidget);

    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
  });
}
