import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:physsnap/core/models/physics_scene.dart';
import 'package:physsnap/main.dart';
import 'package:physsnap/modules/simulation/simulation_port.dart';

void main() {
  test('MechanicsEngine steps all 7 mechanics presets smoothly', () {
    final presets = buildDefaultPresetScenes()
        .where((s) => s.engine == 'mechanics_2d')
        .toList();
    expect(presets.length, 7);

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

  test('Orthogonal force decomposition matches analytical formulas', () {
    // 1. Inclined plane: 30°, 2kg, μ=0.25
    final incline = buildDefaultPresetScenes()
        .firstWhere((s) => s.category == 'inclined_plane');
    final incEngine = MechanicsEngine(incline);
    incEngine.step(1.0 / 60.0);
    final block = incEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'block_a');
    final d = block.decomposition;
    expect(d, isNotNull);
    expect(d!.axisA!.length, closeTo(2.0 * 9.8 * 0.5, 0.05)); // G∥ = 9.8 N
    expect(d.axisB!.length, closeTo(2.0 * 9.8 * math.sqrt(3) / 2, 0.05)); // G⊥ ≈ 16.97 N
    // Vector sum G∥ + G⊥ must equal G = (0, -mg)
    final sum = d.axisA! + d.axisB!;
    expect(sum.x, closeTo(0.0, 1e-3));
    expect(sum.y, closeTo(-2.0 * 9.8, 1e-2));
    expect(d.reactionForces.any((r) => r.symbol == 'N'), isTrue);
    expect(d.reactionForces.any((r) => r.symbol == 'f'), isTrue);

    // 2. Pulley: T = 2 * mA * mB * g / (mA + mB) = 23.52 N
    final pulley = buildDefaultPresetScenes()
        .firstWhere((s) => s.category == 'pulley');
    final pulEngine = MechanicsEngine(pulley);
    final aSnap = pulEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'block_a');
    final tForce = aSnap.decomposition!.reactionForces
        .firstWhere((r) => r.symbol == 'T');
    expect(tForce.force.y, closeTo(2.0 * 2.0 * 3.0 * 9.8 / 5.0, 0.05));

    // 3. Pendulum: G_t + G_r == G and tension T > 0
    final pendulum = buildDefaultPresetScenes()
        .firstWhere((s) => s.category == 'pendulum');
    final penEngine = MechanicsEngine(pendulum);
    penEngine.step(1.0 / 60.0);
    final bob = penEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'bob');
    final pd = bob.decomposition!;
    final pSum = pd.axisA! + pd.axisB!;
    expect(pSum.x, closeTo(0.0, 1e-2));
    expect(pSum.y, closeTo(-9.8, 1e-2));
    expect(pd.reactionForces.first.force.length, greaterThan(5.0));
  });

  test('Ghost baseline persists across control changes and clears on scene switch', () {
    final presets = buildDefaultPresetScenes();
    final incline = presets.firstWhere((s) => s.category == 'inclined_plane');
    final pulley = presets.firstWhere((s) => s.category == 'pulley');
    final engine = MechanicsEngine(incline);

    for (var i = 0; i < 30; i++) {
      engine.step(1.0 / 60.0);
    }
    final label = engine.captureGhostBaseline();
    expect(engine.hasGhostBaseline, isTrue);
    expect(label, contains('2kg'));
    final ghostLen = engine.ghostBaseline!.speedHistory.length;
    expect(ghostLen, greaterThan(3));

    // Adjusting mass rebuilds world but preserves locked ghost baseline
    final massCtrl = incline.controls.firstWhere((c) => c.property == 'mass');
    engine.applyControl(massCtrl, 10.0);
    expect(engine.hasGhostBaseline, isTrue);
    expect(engine.ghostBaseline!.speedHistory.length, ghostLen);

    // Switching to another scene clears ghost baseline cleanly
    engine.loadScene(pulley);
    expect(engine.hasGhostBaseline, isFalse);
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

  test('Projectile motion preserves horizontal vx and follows parabola', () {
    final scene = buildDefaultPresetScenes()
        .firstWhere((s) => s.category == 'projectile');
    final engine = MechanicsEngine(scene);
    final parabola = engine.computeTheoreticalParabola();
    expect(parabola.length, greaterThan(20));

    final initialVx = 8.0 * math.cos(math.pi / 4);
    for (var i = 0; i < 20; i++) {
      engine.step(1.0 / 60.0);
    }
    final snap = engine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'projectile');
    // Zero air resistance: horizontal vx stays constant while vy decreases by g*t
    expect(snap.velocity.x, closeTo(initialVx, 0.15));
    expect(snap.velocity.y, closeTo(initialVx - 9.8 * engine.elapsedTime, 0.2));

    // Adjusting launch speed updates initial velocity components
    final speedCtrl =
        scene.controls.firstWhere((c) => c.property == 'launch_speed');
    engine.applyControl(speedCtrl, 10.0, oldValueOverride: 8.0);
    final afterSnap = engine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'projectile');
    expect(afterSnap.velocity.length, closeTo(10.0, 0.1));
  });

  test('Spring oscillator obeys Hooke law and pulls mass upward when stretched', () {
    final scene = buildDefaultPresetScenes()
        .firstWhere((s) => s.category == 'spring');
    final engine = MechanicsEngine(scene);
    expect(engine.springEquilibriumY, isNotNull);

    final startY = engine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'oscillator')
        .position
        .y;
    for (var i = 0; i < 30; i++) {
      engine.step(1.0 / 60.0);
    }
    final moved = engine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'oscillator');
    // Started stretched below equilibrium -> spring restores mass upward
    expect(moved.position.y, greaterThan(startY + 0.1));
    expect(
      moved.decomposition!.reactionForces.any((f) => f.symbol == 'F_弹'),
      isTrue,
    );

    final kCtrl = scene.controls.firstWhere((c) => c.property == 'stiffness');
    engine.applyControl(kCtrl, 50.0, oldValueOverride: 25.0);
    final expectedT = 2.0 * math.pi * math.sqrt(2.0 / 50.0);
    expect(engine.theoreticalHint, contains(expectedT.toStringAsFixed(2)));
  });

  test('Parallel-series circuit MNA solver obeys Kirchhoff current & voltage laws', () {
    final scene = buildDefaultPresetScenes()
        .firstWhere((s) => s.category == 'parallel_circuit');
    final engine = CircuitEngine(scene.circuitNetlist);

    // R_par = (120 * 240) / (120 + 240) = 80 Ω; R_total = 60 + 80 = 140 Ω
    expect(engine.equivalentResistanceOhm, closeTo(140.0, 0.2));
    expect(engine.totalCurrentA, closeTo(12.0 / 140.0, 0.001));

    final r1 = engine.resistors.firstWhere((r) => r.id == 'R1');
    final r2 = engine.resistors.firstWhere((r) => r.id == 'R2');
    final r3 = engine.resistors.firstWhere((r) => r.id == 'R3');

    // Parallel branches have identical voltage drop
    expect(r2.voltageDropV.abs(), closeTo(r3.voltageDropV.abs(), 0.02));
    // KVL: U_R1 + U_par == 12V
    expect(r1.voltageDropV.abs() + r2.voltageDropV.abs(), closeTo(12.0, 0.05));
    // KCL: I_R2 + I_R3 == I_total
    expect(
      r2.currentA.abs() + r3.currentA.abs(),
      closeTo(engine.totalCurrentA, 0.001),
    );
  });

  test('Lever weight sliding updates lever arms and balances torque in real time', () {
    final scene = buildDefaultPresetScenes()
        .firstWhere((s) => s.category == 'lever');
    final engine = MechanicsEngine(scene);

    // Default: left 4kg @ 1.5m (τ₁ = 58.8 N·m) vs right 2kg @ 2.5m (τ₂ = 49.0 N·m)
    final before = engine.getLeverArmSnapshot();
    expect(before, isNotNull);
    expect(before!.leftArmM, closeTo(1.5, 0.02));
    expect(before.rightArmM, closeTo(2.5, 0.02));
    expect(before.isBalanced, isFalse);

    // Slide left weight (4kg) to 1.25m -> 4*1.25 == 2*2.5 -> exact torque balance!
    expect(engine.moveLeverWeightArm('weight_left', -1.25), isTrue);
    final balanced = engine.getLeverArmSnapshot()!;
    expect(balanced.leftArmM, closeTo(1.25, 0.02));
    expect(balanced.rightArmM, closeTo(2.50, 0.02));
    expect(balanced.isBalanced, isTrue);
    expect(engine.theoreticalHint, contains('平衡'));

    // Stepping after balance keeps lever nearly horizontal
    for (var i = 0; i < 30; i++) {
      engine.step(1.0 / 60.0);
    }
    expect(engine.getLeverArmSnapshot()!.beamAngle.abs(), lessThan(0.08));

    // Extreme values clamp safely onto the beam without crossing the fulcrum
    engine.moveLeverWeightArm('weight_left', -99.0);
    expect(engine.getLeverArmSnapshot()!.leftArmM, lessThan(2.9));
    engine.moveLeverWeightArm('weight_left', 5.0);
    expect(engine.getLeverArmSnapshot()!.leftArmM, greaterThanOrEqualTo(0.44));
  });

  test('Collision metrics track momentum conservation and inelastic kinetic energy loss', () {
    final scene = buildDefaultPresetScenes()
        .firstWhere((s) => s.category == 'collision');
    final engine = MechanicsEngine(scene);

    // 1. Elastic collision (e = 1.0): p0 = 10 kg·m/s, Ek0 = 25 J
    for (var i = 0; i < 45; i++) {
      engine.step(1.0 / 60.0);
    }
    final elastic = engine.getCollisionMetrics();
    expect(elastic, isNotNull);
    expect(elastic!.initialMomentum, closeTo(10.0, 0.05));
    expect(elastic.currentMomentum, closeTo(10.0, 0.35));
    expect(elastic.energyLossPct, lessThan(5.0));

    // 2. Perfectly inelastic collision (e = 0.0): momentum conserved, Ek loss ≈ m2/(m1+m2) = 60%
    final eCtrl = scene.controls.firstWhere((c) => c.property == 'restitution');
    engine.applyControl(eCtrl, 0.0, oldValueOverride: 1.0);
    for (var i = 0; i < 45; i++) {
      engine.step(1.0 / 60.0);
    }
    final inelastic = engine.getCollisionMetrics()!;
    expect(inelastic.currentMomentum, closeTo(10.0, 0.35));
    expect(inelastic.energyLossPct, closeTo(60.0, 5.0));
  });

  test('Canvas hitTestBody and hitTestElement accurately detect drawn objects', () {
    const canvasSize = Size(400, 320);

    // 1. Mechanics hit-testing on inclined plane (dynamic block vs static ramp vs sky)
    final incline = buildDefaultPresetScenes()
        .firstWhere((s) => s.category == 'inclined_plane');
    final mEngine = MechanicsEngine(incline);
    final snaps = mEngine.getBodySnapshots();
    final block = snaps.firstWhere((b) => b.spec.id == 'block_a');
    final blockScreen = MechanicsCanvas.toScreen(
      block.position,
      canvasSize,
      category: incline.category,
    );

    expect(
      MechanicsCanvas.hitTestBody(mEngine, blockScreen, canvasSize),
      equals('block_a'),
    );
    expect(
      MechanicsCanvas.hitTestBody(
        mEngine,
        blockScreen,
        canvasSize,
        includeStatic: false,
      ),
      equals('block_a'),
    );

    // Ramp interior centroid: hit when includeStatic=true, ignored when includeStatic=false
    final ramp = snaps.firstWhere((b) => b.spec.bodyType == 'static');
    final rampCenterWorld = (ramp.worldVertices[0] +
            ramp.worldVertices[1] +
            ramp.worldVertices[2]) /
        3.0;
    final rampScreen = MechanicsCanvas.toScreen(
      rampCenterWorld,
      canvasSize,
      category: incline.category,
    );
    expect(
      MechanicsCanvas.hitTestBody(mEngine, rampScreen, canvasSize),
      equals(ramp.spec.id),
    );
    expect(
      MechanicsCanvas.hitTestBody(
        mEngine,
        rampScreen,
        canvasSize,
        includeStatic: false,
      ),
      isNull,
    );

    // Empty top-right sky must return null
    expect(
      MechanicsCanvas.hitTestBody(
        mEngine,
        const Offset(390, 12),
        canvasSize,
      ),
      isNull,
    );

    // 2. Circuit hit-testing on series circuit (switch S1 vs resistor vs empty corner)
    final circuit = buildDefaultPresetScenes()
        .firstWhere((s) => s.engine == 'circuit_js');
    final cEngine = CircuitEngine(circuit.circuitNetlist);
    expect(
      CircuitCanvas.hitTestElement(cEngine, const Offset(8, 8), canvasSize),
      isNull,
    );
    // Find switch screen center by verifying hitTestElement returns switch id somewhere near top-center
    String? foundSwitch;
    for (double x = 80; x <= 320; x += 12) {
      for (double y = 40; y <= 280; y += 12) {
        final hit = CircuitCanvas.hitTestElement(
          cEngine,
          Offset(x, y),
          canvasSize,
          switchesOnly: true,
        );
        if (hit != null) {
          foundSwitch = hit;
          break;
        }
      }
      if (foundSwitch != null) break;
    }
    expect(foundSwitch, equals('S1'));
  });

  testWidgets('Decoupled MechanicsOverlay and CircuitOverlay render cleanly',
      (tester) async {
    final incline = buildDefaultPresetScenes()
        .firstWhere((s) => s.category == 'inclined_plane');
    final mEngine = MechanicsEngine(incline);
    final circuit = buildDefaultPresetScenes()
        .firstWhere((s) => s.engine == 'circuit_js');
    final cEngine = CircuitEngine(circuit.circuitNetlist);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SizedBox(
                width: 360,
                height: 220,
                child: Stack(
                  children: [
                    MechanicsCanvas(
                      engine: mEngine,
                      showVectors: true,
                      showTrails: true,
                      showOverlay: false,
                      onInteractionChanged: () {},
                    ),
                    MechanicsOverlay(
                      engine: mEngine,
                      showVectors: true,
                      zoomScale: 2.5,
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 360,
                height: 220,
                child: Stack(
                  children: [
                    CircuitCanvas(
                      engine: cEngine,
                      showOverlay: false,
                      onSwitchToggled: (_) {},
                    ),
                    CircuitOverlay(engine: cEngine),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(MechanicsOverlay), findsOneWidget);
    expect(find.byType(CircuitOverlay), findsOneWidget);
  });

  test('Backend motion.py projectile and spring scenes simulate accurately and round-trip motion/exam', () {
    // 1. Backend projectile (20m high cliff, 10m/s right, empty joints)
    final projJson = <String, dynamic>{
      'scene_id': 'demo_projectile',
      'title': '平抛运动',
      'category': 'projectile',
      'engine': 'mechanics_2d',
      'problem_summary': '从 20m 高处以 10m/s 水平抛出',
      'world': {'gravity': 9.8, 'time_scale': 1.0},
      'motion': {'height_m': 20.0, 'speed_ms': 10.0, 'direction': 'right'},
      'exam': {'cup_x_m': 20.0},
      'bodies': [
        {
          'id': 'ball',
          'label': '质点',
          'shape': 'circle',
          'body_type': 'dynamic',
          'x': 0.0,
          'y': 20.0,
          'vx': 10.0,
          'vy': 0.0,
          'mass': 1.0,
        },
      ],
      'joints': <dynamic>[],
      'controls': [
        {
          'id': 'ctrl_height_m',
          'label': '离地高度',
          'target_id': 'motion',
          'property': 'height_m',
          'min_value': 0.1,
          'max_value': 100.0,
          'step': 0.1,
          'current_value': 20.0,
          'unit': 'm',
        },
        {
          'id': 'ctrl_speed_ms',
          'label': '水平初速大小',
          'target_id': 'motion',
          'property': 'speed_ms',
          'min_value': 0.1,
          'max_value': 50.0,
          'step': 0.1,
          'current_value': 10.0,
          'unit': 'm/s',
        },
      ],
    };

    final projScene = PhysicsSceneDSL.fromJson(projJson);
    expect(projScene.toJson()['motion'], isNotNull);
    expect(projScene.toJson()['exam'], equals({'cup_x_m': 20.0}));

    final projEngine = MechanicsEngine(projScene);
    final initialBall = projEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'ball');
    // Fits comfortably inside 10.6 × 7.8 stage even for 20m cliff!
    expect(initialBall.position.y, inInclusiveRange(-2.5, 3.0));
    expect(initialBall.velocity.x, closeTo(10.0, 0.05));
    expect(projEngine.computeTheoreticalParabola().length, greaterThan(20));

    for (var i = 0; i < 30; i++) {
      projEngine.step(1.0 / 60.0);
    }
    final midBall = projEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'ball');
    expect(midBall.velocity.x, closeTo(10.0, 0.15));
    expect(midBall.velocity.y, closeTo(-9.8 * projEngine.elapsedTime, 0.25));

    // Slider change updates motion['speed_ms'] and keeps serialized joints empty
    final speedCtrl =
        projScene.controls.firstWhere((c) => c.property == 'speed_ms');
    projEngine.applyControl(speedCtrl, 15.0, oldValueOverride: 10.0);
    expect(projEngine.scene.motion!['speed_ms'], equals(15.0));
    expect(projEngine.scene.joints, isEmpty);

    // 2. Backend horizontal SHM spring (m=1kg, k=40N/m, A=0.1m, empty joints)
    final springJson = <String, dynamic>{
      'scene_id': 'demo_spring',
      'title': '弹簧振子',
      'category': 'spring',
      'engine': 'mechanics_2d',
      'problem_summary': '光滑水平面，从振幅处静止释放',
      'world': {'gravity': 9.8, 'time_scale': 1.0},
      'motion': {
        'mass_kg': 1.0,
        'stiffness_n_m': 40.0,
        'amplitude_m': 0.1,
        'axis': 'horizontal',
        'start': 'positive',
      },
      'exam': <String, dynamic>{},
      'bodies': [
        {
          'id': 'block',
          'label': '振子',
          'shape': 'box',
          'body_type': 'dynamic',
          'x': 0.1,
          'y': 0.0,
          'mass': 1.0,
        },
      ],
      'joints': <dynamic>[],
      'controls': [
        {
          'id': 'ctrl_stiffness_n_m',
          'label': '劲度系数',
          'target_id': 'motion',
          'property': 'stiffness_n_m',
          'min_value': 1.0,
          'max_value': 500.0,
          'step': 1.0,
          'current_value': 40.0,
          'unit': 'N/m',
        },
      ],
    };

    final springScene = PhysicsSceneDSL.fromJson(springJson);
    final springEngine = MechanicsEngine(springScene);
    expect(springEngine.springEquilibriumX, equals(0.0));
    // Runtime synthesized spring renders coil, while serialized scene.joints stays empty for backend
    expect(springEngine.getJointSnapshots().any((j) => j.spec.type == 'spring'), isTrue);
    expect(springEngine.scene.joints, isEmpty);

    final startBlock = springEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'block');
    final fElastic = startBlock.decomposition!.reactionForces
        .firstWhere((f) => f.symbol == 'F_弹');
    // Hooke's law at x = +0.1m, k = 40N/m -> restoring force = -4.0N
    expect(fElastic.force.x, closeTo(-4.0, 0.15));

    // Stepping pulls block left toward equilibrium
    for (var i = 0; i < 15; i++) {
      springEngine.step(1.0 / 60.0);
    }
    final movedBlock = springEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'block');
    expect(movedBlock.position.x, lessThan(startBlock.position.x - 0.1));

    // Adjusting stiffness updates motion['stiffness_n_m'] cleanly
    final kCtrl =
        springScene.controls.firstWhere((c) => c.property == 'stiffness_n_m');
    springEngine.applyControl(kCtrl, 100.0, oldValueOverride: 40.0);
    expect(springEngine.scene.motion!['stiffness_n_m'], equals(100.0));
  });

  test('Atomic primitive catalog exposes 20 core + 13 extended = 33 RAG cards', () {
    expect(kAtomicPrimitiveCatalog.length, 33);
    expect(kCoreAtomicPrimitives.length, 20);
    expect(kExtendedAtomicPrimitives.length, 13);
    final cards = exportCatalogForRag();
    expect(cards.length, 33);
    expect(cards.every((c) => (c['tags'] as List).isNotEmpty), isTrue);
  });

  test('AtomicSceneCompiler compiles all 12 composite exemplars and MechanicsEngine simulates them accurately', () {
    final demos = buildAtomicDemoScenes();
    expect(demos.length, 12);
    expect(exportAssemblyExemplarsForRag().length, 12);

    // Every single compiled exemplar steps smoothly with valid theoreticalHint
    for (final scene in demos) {
      final eng = MechanicsEngine(scene);
      for (var i = 0; i < 30; i++) {
        eng.step(1.0 / 60.0);
      }
      expect(eng.getBodySnapshots(), isNotEmpty);
      expect(eng.theoreticalHint, isNotNull);
    }

    // 1. Ramp + Pulley: 3kg hanging B pulls 2kg A up 30° ramp
    final rampPulley = demos.firstWhere((s) => s.sceneId == 'asm_ramp_pulley_01');
    final rpEngine = MechanicsEngine(rampPulley);
    for (var i = 0; i < 45; i++) {
      rpEngine.step(1.0 / 60.0);
    }
    final rpSnaps = rpEngine.getBodySnapshots();
    final blockA = rpSnaps.firstWhere((b) => b.spec.id == 'block_a');
    final blockB = rpSnaps.firstWhere((b) => b.spec.id == 'block_b');
    expect(blockB.velocity.y, lessThan(-0.5));
    expect(blockA.velocity.x, lessThan(-0.3));
    expect(blockA.decomposition?.axisALabel, equals('G∥'));

    // 2. Ramp + Spring: combined orthogonal gravity decomposition AND elastic F_弹
    final rampSpring = demos.firstWhere((s) => s.sceneId == 'asm_ramp_spring_01');
    final rsEngine = MechanicsEngine(rampSpring);
    rsEngine.step(1.0 / 60.0);
    final blockS = rsEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'block_s');
    expect(blockS.decomposition?.axisALabel, equals('G∥'));
    expect(
      blockS.decomposition!.reactionForces.any((f) => f.symbol == 'F_弹'),
      isTrue,
    );

    // 3. Conveyor belt: accelerates stationary cargo rightward up to belt speed 4.0 m/s
    final conveyor = demos.firstWhere((s) => s.sceneId == 'asm_conveyor_01');
    final cvEngine = MechanicsEngine(conveyor);
    for (var i = 0; i < 95; i++) {
      cvEngine.step(1.0 / 60.0);
    }
    final cargo = cvEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'cargo');
    expect(cargo.velocity.x, closeTo(4.0, 0.25));

    // 4. Conveyor reverse entry: decelerates from -3m/s and reverses to positive vx
    final cvRev = demos.firstWhere((s) => s.sceneId == 'asm_conveyor_reverse_01');
    final cvRevEngine = MechanicsEngine(cvRev);
    for (var i = 0; i < 85; i++) {
      cvRevEngine.step(1.0 / 60.0);
    }
    final revCargo = cvRevEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'cargo_rev');
    expect(revCargo.velocity.x, greaterThan(1.0));

    // 5. Magnetic field: +q moving right into B(-z) deflects upward with constant speed (zero work)
    final magScene = demos.firstWhere((s) => s.sceneId == 'asm_magnetic_field_01');
    final magEngine = MechanicsEngine(magScene);
    for (var i = 0; i < 35; i++) {
      magEngine.step(1.0 / 60.0);
    }
    final pSnap = magEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'particle_p');
    expect(pSnap.velocity.y, greaterThan(0.5));
    expect(pSnap.velocity.length, closeTo(3.2, 0.25));
    expect(
      pSnap.decomposition!.reactionForces.any((f) => f.symbol == 'F_洛'),
      isTrue,
    );

    // 6. Electric field: +q moving right in downward Ey deflects downward
    final eScene = demos.firstWhere((s) => s.sceneId == 'asm_electric_field_01');
    final eEngine = MechanicsEngine(eScene);
    for (var i = 0; i < 35; i++) {
      eEngine.step(1.0 / 60.0);
    }
    final eSnap = eEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'particle_e');
    expect(eSnap.velocity.y, lessThan(-1.0));
    expect(
      eSnap.decomposition!.reactionForces.any((f) => f.symbol == 'F_电'),
      isTrue,
    );

    // 7. Velocity selector (crossed E + B): qE == qvB keeps particle moving straight!
    final selScene = demos.firstWhere((s) => s.sceneId == 'asm_crossed_fields_01');
    final selEngine = MechanicsEngine(selScene);
    for (var i = 0; i < 50; i++) {
      selEngine.step(1.0 / 60.0);
    }
    final selSnap = selEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'particle_sel');
    expect(selSnap.velocity.y.abs(), lessThan(0.15));
    expect(selSnap.velocity.x, closeTo(3.0, 0.15));

    // 8. 1/4 Circular Arc smooth track: ball slides down & right gaining speed
    final arcScene = demos.firstWhere((s) => s.sceneId == 'asm_arc_track_01');
    final arcEngine = MechanicsEngine(arcScene);
    for (var i = 0; i < 45; i++) {
      arcEngine.step(1.0 / 60.0);
    }
    final arcBall = arcEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'arc_ball');
    expect(arcBall.velocity.x, greaterThan(1.5));

    // 9. Horizontal two-block rope train: a = F / (mA + mB) = 15 / 5 = 3.0 m/s²
    final trainScene =
        demos.firstWhere((s) => s.sceneId == 'asm_double_blocks_rope_01');
    final trainEngine = MechanicsEngine(trainScene);
    for (var i = 0; i < 30; i++) {
      trainEngine.step(1.0 / 60.0);
    }
    final trainA = trainEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'train_a');
    final trainB = trainEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'train_b');
    expect(trainA.velocity.x, closeTo(1.5, 0.3));
    expect(trainB.velocity.x, closeTo(1.5, 0.3));

    // 10. Constant external force parsed directly from coordinate-free AssemblyGraph JSON
    final forceGraph = AssemblyGraph.fromJson({
      'scene_id': 'asm_const_force_json',
      'title': '水平恒力拉物块',
      'problem_summary': '光滑水平面 2kg 物块受 12N 水平向右恒力',
      'primitives': [
        {
          'id': 'g1',
          'type': 'ground',
          'label': '光滑水平面',
          'params': {'friction': 0.0},
        },
        {
          'id': 'm1',
          'type': 'block',
          'label': '物块 (2kg)',
          'params': {'mass': 2.0, 'friction': 0.0},
          'place': {'relation': 'on_ground', 'target': 'g1', 'x': -2.0},
        },
      ],
      'connectors': [
        {
          'id': 'f1',
          'type': 'const_force',
          'from': 'm1',
          'params': {'magnitude': 12.0, 'angle_deg': 0.0},
        },
      ],
    });
    final fEngine = MechanicsEngine(AtomicSceneCompiler.compile(forceGraph));
    for (var i = 0; i < 30; i++) {
      fEngine.step(1.0 / 60.0);
    }
    final pulled = fEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'm1');
    // a = F / m = 12 / 2 = 6 m/s², after 0.5s -> vx ≈ 3.0 m/s
    expect(pulled.velocity.x, closeTo(3.0, 0.25));
    expect(
      pulled.decomposition!.reactionForces.any((f) => f.symbol == 'F_外'),
      isTrue,
    );
  });

  test('Extended atomic primitives: tilted conveyor, buoyancy + spring scale, optics, lever, and circuit rheostat/bulb/meters/internal-r', () {
    // 1. Circuit: E=12V with r=2Ω, rheostat Rp1=10Ω, bulb L1=12Ω, standalone Ammeter A1 & Voltmeter VM1 across bulb
    // Total R = r(2) + Rp1(10) + L1(12) = 24Ω -> I = 0.5A, terminal U = 12 - 0.5*2 = 11V, U_bulb = 6V, P_bulb = 3W
    const extNetlist =
        'v 100 300 100 100 0 0 40 12 0 0 0.5 r=2.0\n'
        'a 100 100 220 100 0\n'
        'h 220 100 360 100 0 10 50\n'
        'b 360 100 360 300 0 12 4.0\n'
        'm 440 100 440 300 0\n'
        'w 360 100 440 100 0\n'
        'w 360 300 440 300 0\n'
        'w 360 300 100 300 0\n';
    final cEngine = CircuitEngine(extNetlist);
    expect(cEngine.totalCurrentA, closeTo(0.5, 0.01));
    expect(cEngine.totalVoltageV, closeTo(11.0, 0.05));
    expect(cEngine.ammeters.single.currentA.abs(), closeTo(0.5, 0.01));
    expect(cEngine.voltmeters.single.voltageDropV.abs(), closeTo(6.0, 0.05));
    expect(cEngine.bulbs.single.powerW, closeTo(3.0, 0.05));
    // Sliding rheostat to 22Ω -> total R = 36Ω -> I = 1/3 A
    cEngine.updateResistance('Rp1', 22.0);
    expect(cEngine.totalCurrentA, closeTo(12.0 / 36.0, 0.01));

    // 2. Tilted conveyor belt lifts block uphill when μ > tan(θ)
    final tiltedBeltScene = AtomicSceneCompiler.compile(
      const AssemblyGraph(
        sceneId: 'asm_tilted_belt',
        title: '倾斜传送带',
        problemSummary: '20° 倾斜传送带向上运输物块',
        primitives: [
          AssemblyPrimitive(
            id: 'conveyor_tilt',
            type: 'conveyor_belt',
            label: '倾斜传送带',
            params: {'length': 6.5, 'speed_ms': 4.0, 'friction': 0.7, 'angle_deg': 20.0},
          ),
          AssemblyPrimitive(
            id: 'box_tilt',
            type: 'block',
            label: '货箱',
            params: {'mass': 2.0, 'width': 0.65, 'height': 0.5, 'friction': 0.7},
            place: AssemblyPlacement(relation: 'on_conveyor', target: 'conveyor_tilt', ratio: 0.2),
          ),
        ],
      ),
    );
    final tbEngine = MechanicsEngine(tiltedBeltScene);
    for (var i = 0; i < 45; i++) {
      tbEngine.step(1.0 / 60.0);
    }
    final tiltBox = tbEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'box_tilt');
    expect(tiltBox.velocity.x, greaterThan(0.5));
    expect(tiltBox.velocity.y, greaterThan(0.15));

    // 3. Liquid tank Archimedes buoyancy + spring_scale dynamometer
    final buoyScene = AtomicSceneCompiler.compile(
      const AssemblyGraph(
        sceneId: 'asm_buoyancy',
        title: '阿基米德浮力与测力计',
        problemSummary: '浮力水槽中的轻木块浮起，重物挂在弹簧测力计上',
        primitives: [
          AssemblyPrimitive(
            id: 'ceil_b',
            type: 'ceiling',
            label: '支架',
            params: {'y': 2.6, 'length': 4.0},
          ),
          AssemblyPrimitive(
            id: 'liquid_water',
            type: 'liquid_tank',
            label: '水槽 (ρ=4.0)',
            params: {'density': 4.0, 'width': 5.4, 'height': 2.8, 'y': -1.2},
          ),
          AssemblyPrimitive(
            id: 'wood',
            type: 'block',
            label: '轻木块',
            params: {'mass': 0.8, 'width': 0.7, 'height': 0.7},
            place: AssemblyPlacement(relation: 'in_liquid', target: 'liquid_water', dx: -1.1, y: -0.6),
          ),
          AssemblyPrimitive(
            id: 'iron',
            type: 'block',
            label: '挂重物',
            params: {'mass': 2.5, 'width': 0.6, 'height': 0.6},
            place: AssemblyPlacement(relation: 'in_liquid', target: 'liquid_water', dx: 1.0, y: -0.3),
          ),
        ],
        connectors: [
          AssemblyConnector(
            id: 'scale_1',
            type: 'spring_scale',
            from: 'ceil_b',
            to: 'iron',
            params: {'stiffness': 40.0, 'rest_length': 2.2},
          ),
        ],
      ),
    );
    final buoyEngine = MechanicsEngine(buoyScene);
    for (var i = 0; i < 10; i++) {
      buoyEngine.step(1.0 / 60.0);
    }
    final woodSnap = buoyEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'wood');
    final ironSnap = buoyEngine
        .getBodySnapshots()
        .firstWhere((b) => b.spec.id == 'iron');
    // Light wood (density ~1.63 < 4.0) accelerates upward in water with F_浮!
    expect(woodSnap.velocity.y, greaterThan(0.2));
    expect(
      woodSnap.decomposition!.reactionForces.any((f) => f.symbol == 'F_浮'),
      isTrue,
    );
    expect(
      ironSnap.decomposition!.reactionForces.any((f) => f.symbol == 'F_拉'),
      isTrue,
    );

    // 4. Geometric optics: convex lens (u = 3.0m, f = 1.5m -> v = 3.00m 倒立实像)
    final opticsScene = AtomicSceneCompiler.compile(
      const AssemblyGraph(
        sceneId: 'asm_optics_lens',
        title: '凸透镜成像',
        problemSummary: '焦距 f=1.5m，物距 u=3.0m 成等大倒立实像',
        world: WorldConfig(gravity: 0.0),
        primitives: [
          AssemblyPrimitive(
            id: 'lens_1',
            type: 'convex_lens',
            label: '凸透镜 (f=1.5m)',
            params: {'focal_length': 1.5, 'x': 0.0, 'y': 0.0},
          ),
          AssemblyPrimitive(
            id: 'light_1',
            type: 'light_source',
            label: '蜡烛',
            params: {'height': 1.1},
            place: AssemblyPlacement(relation: 'free', x: -3.0, y: 0.0),
          ),
        ],
      ),
    );
    final optEngine = MechanicsEngine(opticsScene);
    expect(optEngine.theoreticalHint, contains('v=3.00m'));
    expect(optEngine.theoreticalHint, contains('倒立实像'));

    // 5. Lever assembled via fulcrum + beam + on_beam
    final leverScene = AtomicSceneCompiler.compile(
      const AssemblyGraph(
        sceneId: 'asm_lever_atomic',
        title: '原子拼装杠杆',
        problemSummary: '支点+横梁+左右砝码',
        primitives: [
          AssemblyPrimitive(id: 'fulcrum_1', type: 'fulcrum', label: '支点'),
          AssemblyPrimitive(
            id: 'beam_1',
            type: 'beam',
            label: '横梁',
            place: AssemblyPlacement(relation: 'mount_on', target: 'fulcrum_1'),
          ),
          AssemblyPrimitive(
            id: 'w_l',
            type: 'block',
            label: '左砝码',
            params: {'mass': 2.0, 'width': 0.5, 'height': 0.5},
            place: AssemblyPlacement(relation: 'on_beam', target: 'beam_1', dx: -2.0),
          ),
          AssemblyPrimitive(
            id: 'w_r',
            type: 'block',
            label: '右砝码',
            params: {'mass': 2.0, 'width': 0.5, 'height': 0.5},
            place: AssemblyPlacement(relation: 'on_beam', target: 'beam_1', dx: 2.0),
          ),
        ],
      ),
    );
    final levEngine = MechanicsEngine(leverScene);
    for (var i = 0; i < 20; i++) {
      levEngine.step(1.0 / 60.0);
    }
    expect(levEngine.getJointSnapshots().length, 3);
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
