import 'dart:math' as math;

import 'package:forge2d/forge2d.dart';

import '../../../core/models/physics_scene.dart';

class ForceVectorSpec {
  final String symbol;
  final Vector2 force; // World-space vector in Newtons (X right, Y up)
  final String kind; // 'normal' | 'friction' | 'tension'

  const ForceVectorSpec({
    required this.symbol,
    required this.force,
    required this.kind,
  });
}

class ForceDecomposition {
  final Vector2? axisA; // e.g. G∥ (down-slope) or G_t (tangential restoring)
  final Vector2? axisB; // e.g. G⊥ (into-slope) or G_r (radial)
  final String? axisALabel;
  final String? axisBLabel;
  final double? angleRad; // θ between G and axisB
  final List<ForceVectorSpec> reactionForces; // N, f, T

  const ForceDecomposition({
    this.axisA,
    this.axisB,
    this.axisALabel,
    this.axisBLabel,
    this.angleRad,
    this.reactionForces = const [],
  });

  bool get isNotEmpty =>
      axisA != null || axisB != null || reactionForces.isNotEmpty;
}

class GhostBaseline {
  final String label;
  final Map<String, List<Vector2>> trails;
  final List<TelemetryPoint> speedHistory;

  const GhostBaseline({
    required this.label,
    required this.trails,
    required this.speedHistory,
  });
}

class BodySnapshot {
  final PhysicsBody spec;
  final Vector2 position;
  final double angle;
  final Vector2 velocity;
  final Vector2 acceleration;
  final Vector2 gravityForce;
  final Vector2 netForce;
  final ForceDecomposition? decomposition;
  final List<Vector2> worldVertices; // For polygon/box rendering
  final double kineticEnergy;
  final double potentialEnergy;

  const BodySnapshot({
    required this.spec,
    required this.position,
    required this.angle,
    required this.velocity,
    required this.acceleration,
    required this.gravityForce,
    required this.netForce,
    this.decomposition,
    required this.worldVertices,
    required this.kineticEnergy,
    required this.potentialEnergy,
  });
}

class JointSnapshot {
  final PhysicsJoint spec;
  final Vector2 anchorA;
  final Vector2 anchorB;
  final Vector2? groundAnchorA;
  final Vector2? groundAnchorB;

  const JointSnapshot({
    required this.spec,
    required this.anchorA,
    required this.anchorB,
    this.groundAnchorA,
    this.groundAnchorB,
  });
}

class TelemetryPoint {
  final double time;
  final double value;
  const TelemetryPoint(this.time, this.value);
}

class LeverArmSnapshot {
  final Vector2 beamPosition;
  final double beamAngle;
  final double beamHalfWidth;
  final double beamHalfHeight;
  final String? leftWeightId;
  final String? rightWeightId;
  final double leftArmM;
  final double rightArmM;
  final double leftTorqueNm;
  final double rightTorqueNm;
  final String? slidingWeightId;

  const LeverArmSnapshot({
    required this.beamPosition,
    required this.beamAngle,
    required this.beamHalfWidth,
    required this.beamHalfHeight,
    this.leftWeightId,
    this.rightWeightId,
    required this.leftArmM,
    required this.rightArmM,
    required this.leftTorqueNm,
    required this.rightTorqueNm,
    this.slidingWeightId,
  });

  double get netTorqueNm => leftTorqueNm - rightTorqueNm;
  bool get isBalanced => netTorqueNm.abs() < 0.25;
}

class CollisionMetrics {
  final double initialMomentum;
  final double currentMomentum;
  final double initialKineticEnergy;
  final double currentKineticEnergy;
  final double restitution;

  const CollisionMetrics({
    required this.initialMomentum,
    required this.currentMomentum,
    required this.initialKineticEnergy,
    required this.currentKineticEnergy,
    required this.restitution,
  });

  double get energyLossJ =>
      math.max(0.0, initialKineticEnergy - currentKineticEnergy);

  double get energyLossPct => initialKineticEnergy > 1e-4
      ? (energyLossJ / initialKineticEnergy * 100.0).clamp(0.0, 100.0)
      : 0.0;
}

class MechanicsEngine {
  PhysicsSceneDSL _scene;
  late World _world;
  late Body _groundAnchor;

  final Map<String, Body> _bodies = {};
  final Map<String, PhysicsBody> _specs = {};
  final Map<String, Vector2> _prevVelocities = {};
  final Map<String, Vector2> _accelerations = {};
  final Map<String, List<Vector2>> trails = {};
  final List<TelemetryPoint> speedHistory = [];
  GhostBaseline? ghostBaseline;

  final Map<String, Joint> _leverWeldJoints = {};
  MouseJoint? _mouseJoint;
  String? _slidingLeverWeightId;
  String? draggedBodyId;

  double _initialMomentumX = 0.0;
  double _initialKineticEnergy = 0.0;

  double elapsedTime = 0.0;
  double timeScale = 1.0;
  bool isRunning = true;

  MechanicsEngine(PhysicsSceneDSL initialScene) : _scene = initialScene {
    _rebuildWorld();
  }

  PhysicsSceneDSL get scene => _scene;
  bool get hasGhostBaseline => ghostBaseline != null;
  bool get isSlidingLeverWeight => _slidingLeverWeightId != null;

  void loadScene(PhysicsSceneDSL newScene, {bool autoPlay = true}) {
    _scene = newScene;
    ghostBaseline = null;
    timeScale = newScene.world.timeScale.clamp(0.25, 2.0);
    isRunning = autoPlay;
    _rebuildWorld();
  }

  void reset({bool autoPlay = true}) {
    isRunning = autoPlay;
    _rebuildWorld();
  }

  /// Snapshots current trails and v-t speed curve as a locked baseline for
  /// side-by-side controlled-variable comparison (Ghost Overlay).
  String captureGhostBaseline() {
    final copiedTrails = <String, List<Vector2>>{
      for (final entry in trails.entries)
        entry.key: entry.value.map((pt) => Vector2.copy(pt)).toList(),
    };
    final copiedSpeed = speedHistory
        .map((pt) => TelemetryPoint(pt.time, pt.value))
        .toList();
    final summary = _scene.controls.isNotEmpty
        ? _scene.controls
            .map((c) => '${_shortControlTag(c)}=${_fmt(c.currentValue)}${c.unit}')
            .join(' · ')
        : _scene.title;

    ghostBaseline = GhostBaseline(
      label: summary,
      trails: copiedTrails,
      speedHistory: copiedSpeed,
    );
    return summary;
  }

  void clearGhostBaseline() {
    ghostBaseline = null;
  }

  String _shortControlTag(ParameterControl c) {
    switch (c.property) {
      case 'mass':
        return c.targetId.contains('b') || c.targetId.contains('right') ? 'm₂' : 'm';
      case 'friction':
        return 'μ';
      case 'angle_deg':
        return 'θ';
      case 'gravity':
        return 'g';
      case 'length':
        return 'L';
      case 'vx':
      case 'launch_speed':
        return 'v₀';
      case 'stiffness':
        return 'k';
      case 'restitution':
        return 'e';
      default:
        return c.label;
    }
  }

  /// Formats a human-readable parameter delta description for AI Physics Mentor.
  String formatControlChange(
    ParameterControl control,
    double oldValue,
    double newValue,
  ) {
    final unit = control.unit;
    return '将${control.label}从 ${_fmt(oldValue)}$unit 调整为 ${_fmt(newValue)}$unit';
  }

  /// Applies a slider parameter change and returns a human-readable summary
  /// for the AI Physics Mentor `/api/v1/explain` endpoint.
  String applyControl(
    ParameterControl control,
    double newValue, {
    double? oldValueOverride,
  }) {
    final oldValue = oldValueOverride ?? control.currentValue;
    final updatedControls = _scene.controls
        .map((c) => c.id == control.id ? c.copyWith(currentValue: newValue) : c)
        .toList();

    WorldConfig updatedWorld = _scene.world;
    List<PhysicsBody> updatedBodies = List<PhysicsBody>.from(_scene.bodies);
    List<PhysicsJoint> updatedJoints = List<PhysicsJoint>.from(_scene.joints);

    if (control.property == 'gravity' || control.targetId == 'world') {
      updatedWorld = _scene.world.copyWith(gravity: newValue);
    } else if (control.property == 'stiffness') {
      updatedJoints = _scene.joints.map((j) {
        if (j.id == control.targetId || j.type == 'spring') {
          return j.copyWith(ratio: newValue);
        }
        return j;
      }).toList();
    } else if (control.property == 'length') {
      PhysicsJoint? updatedTargetJoint;
      updatedJoints = _scene.joints.map((j) {
        if (j.id == control.targetId ||
            (_scene.category == 'pendulum' && j.type == 'distance')) {
          updatedTargetJoint = j.copyWith(length: newValue);
          return updatedTargetJoint!;
        }
        return j;
      }).toList();

      // Reposition bob along current swing direction so initial distance matches new length
      if (updatedTargetJoint != null) {
        final pivot = _firstOrNull(
          updatedBodies.where((b) => b.id == updatedTargetJoint!.bodyA),
        );
        final bobIdx = updatedBodies.indexWhere((b) => b.id == updatedTargetJoint!.bodyB);
        if (pivot != null && bobIdx != -1) {
          final bob = updatedBodies[bobIdx];
          final ax = pivot.x + updatedTargetJoint!.anchorA[0];
          final ay = pivot.y + updatedTargetJoint!.anchorA[1];
          final dx = bob.x - ax;
          final dy = bob.y - ay;
          final dist = math.sqrt(dx * dx + dy * dy);
          final nx = dist > 1e-3 ? dx / dist : 0.6;
          final ny = dist > 1e-3 ? dy / dist : -0.8;
          updatedBodies[bobIdx] = bob.copyWith(
            x: ax + nx * newValue,
            y: ay + ny * newValue,
          );
        }
      }
    } else {
      updatedBodies = _scene.bodies.map((b) {
        final isTarget = b.id == control.targetId;
        // For inclined plane, sync friction across both block and ramp so Box2D's
        // sqrt(mu1 * mu2) contact friction matches the slider exactly.
        if (control.property == 'friction' &&
            (_scene.category == 'inclined_plane' || isTarget)) {
          return b.copyWith(friction: newValue);
        }
        // For collision, sync restitution across all dynamic balls so Box2D's
        // max(e1, e2) matches the slider value cleanly.
        if (control.property == 'restitution' &&
            (_scene.category == 'collision' && b.bodyType == 'dynamic' ||
                isTarget)) {
          return b.copyWith(restitution: newValue);
        }
        if (!isTarget) return b;

        switch (control.property) {
          case 'mass':
            final updatedLabel = _replaceParenNumber(b.label, '${_fmt(newValue)}kg');
            return b.copyWith(mass: newValue, label: updatedLabel);
          case 'angle_deg':
            final updatedLabel = b.label.contains('°')
                ? b.label.replaceAll(RegExp(r'\d+(\.\d+)?°'), '${_fmt(newValue)}°')
                : b.label;
            if (_scene.category == 'projectile') {
              final speedCtrl = _firstOrNull(
                _scene.controls.where((c) => c.property == 'launch_speed'),
              );
              final v0 = speedCtrl?.currentValue ??
                  math.sqrt(b.vx * b.vx + b.vy * b.vy);
              final rad = newValue * math.pi / 180.0;
              return b.copyWith(
                angleDeg: newValue,
                vx: v0 * math.cos(rad),
                vy: v0 * math.sin(rad),
                label: updatedLabel,
              );
            }
            return b.copyWith(angleDeg: newValue, label: updatedLabel);
          case 'launch_speed':
            final rad = b.angleDeg * math.pi / 180.0;
            return b.copyWith(
              vx: newValue * math.cos(rad),
              vy: newValue * math.sin(rad),
            );
          case 'vx':
            return b.copyWith(vx: newValue);
          default:
            return b;
        }
      }).toList();

      // If ramp angle changed on an inclined plane, update the dynamic block's angle too.
      if (control.property == 'angle_deg' &&
          _scene.category == 'inclined_plane') {
        updatedBodies = updatedBodies.map((b) {
          if (b.bodyType == 'dynamic') {
            return b.copyWith(angleDeg: newValue);
          }
          return b;
        }).toList();
      }
    }

    _scene = _scene.copyWith(
      world: updatedWorld,
      bodies: updatedBodies,
      joints: updatedJoints,
      controls: updatedControls,
    );

    // Live in-place update for gravity/stiffness/mass in pendulum/lever/spring, or clean rebuild
    // when geometry/initial conditions (angle, friction, vx, launch_speed, restitution, length) change.
    if (control.property == 'gravity') {
      _world.gravity = Vector2(0, -newValue);
      for (final body in _bodies.values) {
        body.setAwake(true);
      }
    } else if (control.property == 'stiffness') {
      for (final body in _bodies.values) {
        body.setAwake(true);
      }
    } else if (control.property == 'mass' &&
        (_scene.category == 'pendulum' ||
            _scene.category == 'lever' ||
            _scene.category == 'spring')) {
      final body = _bodies[control.targetId];
      if (body != null && newValue > 0) {
        final spec = _scene.bodies.firstWhere((b) => b.id == control.targetId);
        _specs[spec.id] = spec;
        final area = _estimateArea(spec);
        for (final f in body.fixtures) {
          f.density = newValue / area;
        }
        body.resetMassData();
        body.setAwake(true);
      }
    } else {
      _rebuildWorld();
      isRunning = true;
    }

    return formatControlChange(control, oldValue, newValue);
  }

  void _rebuildWorld() {
    _world = World(Vector2(0, -_scene.world.gravity));
    _bodies.clear();
    _specs.clear();
    _prevVelocities.clear();
    _accelerations.clear();
    _leverWeldJoints.clear();
    trails.clear();
    speedHistory.clear();
    _mouseJoint = null;
    _slidingLeverWeightId = null;
    draggedBodyId = null;
    _initialMomentumX = 0.0;
    _initialKineticEnergy = 0.0;
    elapsedTime = 0.0;

    // Hidden static anchor body for MouseJoint dragging & invisible safety borders
    _groundAnchor = _world.createBody(BodyDef(type: BodyType.static));
    _addSafetyBoundaries();

    // Pre-calculate ramp geometry if inclined plane so dynamic blocks start cleanly on the slope
    PhysicsBody? rampSpec;
    if (_scene.category == 'inclined_plane') {
      for (final b in _scene.bodies) {
        if (b.bodyType == 'static' && b.shape == 'polygon') {
          rampSpec = b;
          break;
        }
      }
    }

    // Create bodies
    for (final rawSpec in _scene.bodies) {
      final spec = _adjustInitialSpec(rawSpec, rampSpec);
      _specs[spec.id] = spec;

      final bodyType = switch (spec.bodyType) {
        'static' => BodyType.static,
        'kinematic' => BodyType.kinematic,
        _ => BodyType.dynamic,
      };

      final isRampPolygon =
          spec.shape == 'polygon' &&
          (_scene.category == 'inclined_plane' || spec.id.contains('ramp'));
      final isFulcrumPolygon =
          spec.shape == 'polygon' &&
          (_scene.category == 'lever' || spec.id.contains('fulcrum'));

      // Ramp polygon vertices already encode slope angle; dynamic block rotates by -angleDeg
      // to sit parallel to a left-high, right-low wedge.
      double initialAngleRad = 0.0;
      if (!isRampPolygon && !isFulcrumPolygon) {
        if (_scene.category == 'inclined_plane' && bodyType == BodyType.dynamic) {
          initialAngleRad = -spec.angleDeg * math.pi / 180.0;
        } else {
          initialAngleRad = spec.angleDeg * math.pi / 180.0;
        }
      }

      final isZeroDamping = _scene.category == 'pendulum' ||
          _scene.category == 'collision' ||
          _scene.category == 'projectile';
      final bodyDef = BodyDef(
        type: bodyType,
        position: Vector2(spec.x, spec.y),
        angle: initialAngleRad,
        linearVelocity: Vector2(spec.vx, spec.vy),
        linearDamping: isZeroDamping ? 0.0 : (_scene.category == 'spring' ? 0.015 : 0.01),
        angularDamping: isZeroDamping ? 0.0 : (_scene.category == 'spring' ? 0.2 : 0.02),
        fixedRotation: (_scene.category == 'pulley' ||
                _scene.category == 'collision' ||
                _scene.category == 'spring') &&
            bodyType == BodyType.dynamic,
      );

      final body = _world.createBody(bodyDef);
      final shape = _buildShape(spec, isRampPolygon, isFulcrumPolygon);
      final area = _estimateArea(spec);
      final density = (bodyType == BodyType.dynamic && spec.mass > 0)
          ? (spec.mass / area)
          : 0.0;

      final fixtureDef = FixtureDef(
        shape,
        density: density,
        friction: spec.friction,
        restitution: spec.restitution,
      );
      body.createFixture(fixtureDef);

      _bodies[spec.id] = body;
      _prevVelocities[spec.id] = Vector2(spec.vx, spec.vy);
      _accelerations[spec.id] = Vector2.zero();
      if (bodyType == BodyType.dynamic) {
        trails[spec.id] = [Vector2(spec.x, spec.y)];
        _initialMomentumX += spec.mass * spec.vx;
        _initialKineticEnergy +=
            0.5 * spec.mass * (spec.vx * spec.vx + spec.vy * spec.vy);
      }
    }

    // Create joints
    for (final j in _scene.joints) {
      final bodyA = _bodies[j.bodyA];
      final bodyB = _bodies[j.bodyB];
      if (bodyA == null || bodyB == null) continue;

      switch (j.type) {
        case 'pulley':
          final gaA = j.groundAnchorA != null
              ? Vector2(j.groundAnchorA![0], j.groundAnchorA![1])
              : Vector2(-0.6, 3.5);
          final gaB = j.groundAnchorB != null
              ? Vector2(j.groundAnchorB![0], j.groundAnchorB![1])
              : Vector2(0.6, 3.5);
          final anchorA =
              bodyA.position + Vector2(j.anchorA[0], j.anchorA[1]);
          final anchorB =
              bodyB.position + Vector2(j.anchorB[0], j.anchorB[1]);

          final def = PulleyJointDef()
            ..initialize(bodyA, bodyB, gaA, gaB, anchorA, anchorB, j.ratio)
            ..collideConnected = false;
          _world.createJoint(PulleyJoint(def));
          break;

        case 'revolute':
          final worldAnchor =
              bodyA.position + Vector2(j.anchorA[0], j.anchorA[1]);
          final def = RevoluteJointDef()
            ..initialize(bodyA, bodyB, worldAnchor)
            ..collideConnected = false;
          _world.createJoint(RevoluteJoint(def));
          break;

        case 'distance':
          final worldAnchorA =
              bodyA.position + Vector2(j.anchorA[0], j.anchorA[1]);
          final worldAnchorB =
              bodyB.position + Vector2(j.anchorB[0], j.anchorB[1]);
          final def = DistanceJointDef()
            ..initialize(bodyA, bodyB, worldAnchorA, worldAnchorB)
            ..frequencyHz = 0.0
            ..dampingRatio = 0.0
            ..collideConnected = false;
          if (j.length != null && j.length! > 0.1) {
            def.length = j.length!;
          }
          _world.createJoint(DistanceJoint(def));
          break;

        case 'weld':
          final worldAnchor =
              bodyA.position + Vector2(j.anchorA[0], j.anchorA[1]);
          final def = WeldJointDef()
            ..initialize(bodyA, bodyB, worldAnchor)
            ..collideConnected = false;
          final weldJoint = WeldJoint(def);
          _world.createJoint(weldJoint);
          if (_scene.category == 'lever') {
            _leverWeldJoints[j.bodyB] = weldJoint;
          }
          break;
      }
    }
  }

  void _addSafetyBoundaries() {
    // Invisible floor and side bumpers so objects stay in visible workspace
    final floorY = _scene.category == 'pulley' ? -2.8 : -3.4;
    final wallX = _scene.category == 'collision' ? 4.8 : 5.4;
    final wallRestitution = _scene.category == 'collision' ? 0.95 : 0.2;

    void addSegment(Vector2 p1, Vector2 p2, double restitution, double friction) {
      final edge = EdgeShape()..set(p1, p2);
      _groundAnchor.createFixture(
        FixtureDef(edge, restitution: restitution, friction: friction),
      );
    }

    addSegment(Vector2(-wallX, floorY), Vector2(wallX, floorY), 0.1, 0.4);
    addSegment(Vector2(-wallX, floorY), Vector2(-wallX, 5.5), wallRestitution, 0.0);
    addSegment(Vector2(wallX, floorY), Vector2(wallX, 5.5), wallRestitution, 0.0);
  }

  ({double width, double height, double thetaRad}) _computeRampGeometry(
    PhysicsBody spec,
  ) {
    final theta = spec.angleDeg.clamp(5.0, 65.0) * math.pi / 180.0;
    const maxRampHeight = 4.6;
    final rawHeight = spec.width * math.tan(theta);
    if (rawHeight <= maxRampHeight) {
      return (width: spec.width, height: rawHeight, thetaRad: theta);
    }
    // Preserve exact slope angle θ by shrinking base width when height exceeds cap
    final effectiveWidth = maxRampHeight / math.tan(theta);
    return (width: effectiveWidth, height: maxRampHeight, thetaRad: theta);
  }

  PhysicsBody _adjustInitialSpec(PhysicsBody spec, PhysicsBody? rampSpec) {
    // Place inclined-plane block cleanly tangent to the ramp hypotenuse for any angle θ
    if (_scene.category == 'inclined_plane' &&
        spec.bodyType == 'dynamic' &&
        rampSpec != null) {
      final geom = _computeRampGeometry(rampSpec);
      final theta = geom.thetaRad;
      final leftX = rampSpec.x - geom.width / 2.0;
      final baseY = rampSpec.y;
      final topX = leftX;
      final topY = baseY + geom.height;
      final slopeLen = geom.width / math.cos(theta);

      // Position block cleanly near upper-middle of hypotenuse
      final distFromTop = (spec.width / 2.0 + 0.55).clamp(0.55, slopeLen * 0.42);
      final contactX = topX + distFromTop * math.cos(theta);
      final contactY = topY - distFromTop * math.sin(theta);

      // Offset center outward perpendicular to slope by half-height + tiny clearance
      final normalOffset = (spec.height / 2.0) + 0.01;
      final cx = contactX + normalOffset * math.sin(theta);
      final cy = contactY + normalOffset * math.cos(theta);
      return spec.copyWith(x: cx, y: cy, angleDeg: rampSpec.angleDeg);
    }
    return spec;
  }

  Shape _buildShape(PhysicsBody spec, bool isRampPolygon, bool isFulcrumPolygon) {
    if (spec.shape == 'circle') {
      return CircleShape()..radius = math.max(0.15, spec.radius);
    }
    if (isRampPolygon) {
      final geom = _computeRampGeometry(spec);
      final halfW = geom.width / 2.0;
      return PolygonShape()
        ..set([
          Vector2(-halfW, 0.0),
          Vector2(halfW, 0.0),
          Vector2(-halfW, geom.height),
        ]);
    }
    if (isFulcrumPolygon) {
      final halfW = spec.width / 2.0;
      return PolygonShape()
        ..set([
          Vector2(-halfW, 0.0),
          Vector2(halfW, 0.0),
          Vector2(0.0, spec.height),
        ]);
    }
    return PolygonShape()
      ..setAsBoxXY(
        math.max(0.1, spec.width / 2.0),
        math.max(0.1, spec.height / 2.0),
      );
  }

  double _estimateArea(PhysicsBody spec) {
    if (spec.shape == 'circle') {
      return math.pi * spec.radius * spec.radius;
    }
    return math.max(0.04, spec.width * spec.height);
  }

  void step(double dt) {
    if (!isRunning && _mouseJoint == null) return;
    final clampedDt = dt.clamp(0.0, 1.0 / 30.0) * timeScale;
    if (clampedDt <= 0) return;

    // Fixed sub-steps for crisp, stable Box2D constraint & Hooke spring solving
    const subSteps = 4;
    final subDt = clampedDt / subSteps;
    for (var i = 0; i < subSteps; i++) {
      _applySpringForces();
      _world.stepDt(subDt);
    }
    elapsedTime += clampedDt;

    double primarySpeed = 0.0;
    bool recordedPrimary = false;

    for (final entry in _bodies.entries) {
      final id = entry.key;
      final body = entry.value;
      if (body.bodyType != BodyType.dynamic) continue;

      final vel = body.linearVelocity;
      final prevVel = _prevVelocities[id] ?? Vector2.zero();
      final accel = (vel - prevVel) / clampedDt;
      // Exponential smoothing for readable force arrows
      final prevAcc = _accelerations[id] ?? Vector2.zero();
      _accelerations[id] = prevAcc * 0.65 + accel * 0.35;
      _prevVelocities[id] = Vector2.copy(vel);

      final trail = trails[id];
      if (trail != null) {
        if (trail.isEmpty || (trail.last - body.position).length > 0.08) {
          trail.add(Vector2.copy(body.position));
          if (trail.length > 90) {
            trail.removeAt(0);
          }
        }
      }

      if (!recordedPrimary) {
        primarySpeed = vel.length;
        recordedPrimary = true;
      }
    }

    if (recordedPrimary) {
      if (speedHistory.isEmpty || elapsedTime - speedHistory.last.time >= 0.04) {
        speedHistory.add(TelemetryPoint(elapsedTime, primarySpeed));
        if (speedHistory.length > 120) {
          speedHistory.removeAt(0);
        }
      }
    }
  }

  void _applySpringForces() {
    for (final j in _scene.joints) {
      if (j.type != 'spring') continue;
      final bodyA = _bodies[j.bodyA];
      final bodyB = _bodies[j.bodyB];
      if (bodyA == null || bodyB == null) continue;

      final pA = bodyA.worldPoint(Vector2(j.anchorA[0], j.anchorA[1]));
      final pB = bodyB.worldPoint(Vector2(j.anchorB[0], j.anchorB[1]));
      final delta = pB - pA;
      final dist = delta.length;
      if (dist < 1e-4) continue;

      final dir = delta / dist;
      final k = j.ratio > 0 ? j.ratio : 25.0;
      final restLen = (j.length != null && j.length! > 0.1) ? j.length! : 1.8;
      final stretch = dist - restLen;
      final relVelAlong = (bodyB.linearVelocity - bodyA.linearVelocity).dot(dir);
      const damping = 0.12;
      final forceMag = -k * stretch - damping * relVelAlong;
      bodyB.applyForce(dir * forceMag);
    }
  }

  /// Tests whether [worldPoint] hits any physics body in the world.
  ///
  /// Dynamic bodies are checked before static bodies so a movable object
  /// resting on a ramp or floor takes priority. Set [includeStatic] to `false`
  /// to query only draggable dynamic bodies. [touchPadding] expands hit testing
  /// outward from exact fixture geometry in world meters.
  String? hitTestBody(
    Vector2 worldPoint, {
    bool includeStatic = true,
    double touchPadding = 0.0,
  }) {
    // 1. Exact fixture containment: dynamic bodies first, then static bodies
    for (final entry in _bodies.entries) {
      final body = entry.value;
      if (body.bodyType != BodyType.dynamic) continue;
      for (final fixture in body.fixtures) {
        if (fixture.testPoint(worldPoint)) return entry.key;
      }
    }
    if (includeStatic) {
      for (final entry in _bodies.entries) {
        final body = entry.value;
        if (body.bodyType == BodyType.dynamic) continue;
        for (final fixture in body.fixtures) {
          if (fixture.testPoint(worldPoint)) return entry.key;
        }
      }
    }

    if (touchPadding <= 0.0) return null;

    // 2. Nearest fixture edge within [touchPadding] meters (dynamic preferred)
    String? bestId;
    double bestDist = touchPadding;
    for (final passDynamic in [true, false]) {
      if (!passDynamic && !includeStatic) break;
      for (final entry in _bodies.entries) {
        final body = entry.value;
        final isDyn = body.bodyType == BodyType.dynamic;
        if (isDyn != passDynamic) continue;
        final d = _distanceToBody(body, worldPoint);
        if (d <= bestDist) {
          bestDist = d;
          bestId = entry.key;
        }
      }
      if (bestId != null) return bestId;
    }
    return bestId;
  }

  double _distanceToBody(Body body, Vector2 worldPoint) {
    double minDist = double.infinity;
    for (final fixture in body.fixtures) {
      if (fixture.testPoint(worldPoint)) return 0.0;
      final shape = fixture.shape;
      if (shape is CircleShape) {
        final d = math.max(0.0, (body.position - worldPoint).length - shape.radius);
        if (d < minDist) minDist = d;
      } else if (shape is PolygonShape && shape.vertices.isNotEmpty) {
        final verts = shape.vertices;
        for (var i = 0; i < verts.length; i++) {
          final a = body.worldPoint(verts[i]);
          final b = body.worldPoint(verts[(i + 1) % verts.length]);
          final d = _pointToSegmentDistance(worldPoint, a, b);
          if (d < minDist) minDist = d;
        }
      }
    }
    return minDist;
  }

  double _pointToSegmentDistance(Vector2 p, Vector2 a, Vector2 b) {
    final ab = b - a;
    final lenSq = ab.length2;
    if (lenSq < 1e-8) return (p - a).length;
    final t = ((p - a).dot(ab) / lenSq).clamp(0.0, 1.0);
    final proj = a + ab * t;
    return (p - proj).length;
  }

  // --- Interactive Touch Dragging via Box2D MouseJoint & Lever Arm Sliding ---

  bool startDrag(Vector2 worldPoint) {
    endDrag();

    // In lever scenarios, touching a weight slides it along the beam to adjust lever arm L₁/L₂.
    if (_scene.category == 'lever' && _bodies.containsKey('beam')) {
      String? hitWeightId;
      for (final entry in _bodies.entries) {
        if (entry.key == 'beam' || entry.value.bodyType != BodyType.dynamic) {
          continue;
        }
        for (final fixture in entry.value.fixtures) {
          if (fixture.testPoint(worldPoint)) {
            hitWeightId = entry.key;
            break;
          }
        }
        if (hitWeightId != null) break;
      }
      if (hitWeightId == null) {
        double bestDist = 0.95;
        for (final entry in _bodies.entries) {
          if (entry.key == 'beam' || entry.value.bodyType != BodyType.dynamic) {
            continue;
          }
          final d = (entry.value.position - worldPoint).length;
          if (d < bestDist) {
            bestDist = d;
            hitWeightId = entry.key;
          }
        }
      }
      if (hitWeightId != null) {
        _slidingLeverWeightId = hitWeightId;
        draggedBodyId = hitWeightId;
        _bodies['beam']?.setAwake(true);
        _bodies[hitWeightId]?.setAwake(true);
        return true;
      }
    }

    Body? hitBody;
    String? hitId;

    for (final entry in _bodies.entries) {
      final body = entry.value;
      if (body.bodyType != BodyType.dynamic) continue;
      for (final fixture in body.fixtures) {
        if (fixture.testPoint(worldPoint)) {
          hitBody = body;
          hitId = entry.key;
          break;
        }
      }
      if (hitBody != null) break;
    }

    // Generous touch hit-radius fallback for small bodies on mobile screens
    if (hitBody == null) {
      double bestDist = 0.85;
      for (final entry in _bodies.entries) {
        final body = entry.value;
        if (body.bodyType != BodyType.dynamic) continue;
        final d = (body.position - worldPoint).length;
        if (d < bestDist) {
          bestDist = d;
          hitBody = body;
          hitId = entry.key;
        }
      }
    }

    if (hitBody == null || hitId == null) return false;

    final def = MouseJointDef()
      ..bodyA = _groundAnchor
      ..bodyB = hitBody
      ..target.setFrom(worldPoint)
      ..maxForce = 1200.0 * math.max(1.0, hitBody.mass)
      ..frequencyHz = 6.0
      ..dampingRatio = 0.75;

    final joint = MouseJoint(def);
    _world.createJoint(joint);
    _mouseJoint = joint;
    draggedBodyId = hitId;
    hitBody.setAwake(true);
    return true;
  }

  void updateDrag(Vector2 worldPoint) {
    if (_slidingLeverWeightId != null) {
      final beamBody = _bodies['beam'];
      if (beamBody != null) {
        final localPt = beamBody.localPoint(worldPoint);
        moveLeverWeightArm(_slidingLeverWeightId!, localPt.x);
      }
      return;
    }
    _mouseJoint?.setTarget(worldPoint);
  }

  void endDrag() {
    if (_mouseJoint != null) {
      _world.destroyJoint(_mouseJoint!);
      _mouseJoint = null;
    }
    _slidingLeverWeightId = null;
    draggedBodyId = null;
  }

  /// Slides a lever weight along the beam to [desiredLocalX] (meters from fulcrum),
  /// rebuilding its WeldJoint in-place without resetting the simulation.
  bool moveLeverWeightArm(String weightId, double desiredLocalX) {
    if (_scene.category != 'lever') return false;
    final beamBody = _bodies['beam'];
    final beamSpec = _specs['beam'];
    final weightBody = _bodies[weightId];
    final weightSpec = _specs[weightId];
    if (beamBody == null ||
        beamSpec == null ||
        weightBody == null ||
        weightSpec == null) {
      return false;
    }

    final beamHalfW = beamSpec.width / 2.0;
    final beamHalfH = beamSpec.height / 2.0;
    final weightHalfW = weightSpec.width / 2.0;
    final weightHalfH = weightSpec.height / 2.0;

    final minClearance = math.max(0.45, weightHalfW + 0.15);
    final maxEdge = math.max(minClearance, beamHalfW - weightHalfW - 0.05);

    final isLeft = weightId.contains('left') ||
        (!weightId.contains('right') && weightSpec.x < 0);
    final clampedX = isLeft
        ? desiredLocalX.clamp(-maxEdge, -minClearance)
        : desiredLocalX.clamp(minClearance, maxEdge);

    final oldJoint = _leverWeldJoints.remove(weightId);
    if (oldJoint != null) {
      _world.destroyJoint(oldJoint);
    }

    final newWorldCenter =
        beamBody.worldPoint(Vector2(clampedX, beamHalfH + weightHalfH));
    weightBody.setTransform(newWorldCenter, beamBody.angle);
    weightBody.linearVelocity = Vector2.zero();
    weightBody.angularVelocity = beamBody.angularVelocity;

    final weldWorldAnchor = beamBody.worldPoint(Vector2(clampedX, beamHalfH));
    final def = WeldJointDef()
      ..initialize(beamBody, weightBody, weldWorldAnchor)
      ..collideConnected = false;
    final newJoint = WeldJoint(def);
    _world.createJoint(newJoint);
    _leverWeldJoints[weightId] = newJoint;

    beamBody.setAwake(true);
    weightBody.setAwake(true);

    final updatedWeightSpec = weightSpec.copyWith(x: clampedX);
    _specs[weightId] = updatedWeightSpec;
    final updatedBodies = _scene.bodies
        .map((b) => b.id == weightId ? updatedWeightSpec : b)
        .toList();
    final updatedJoints = _scene.joints.map((j) {
      if (j.type == 'weld' && j.bodyB == weightId) {
        return PhysicsJoint(
          id: j.id,
          type: j.type,
          bodyA: j.bodyA,
          bodyB: j.bodyB,
          anchorA: [clampedX, beamHalfH],
          anchorB: j.anchorB,
          groundAnchorA: j.groundAnchorA,
          groundAnchorB: j.groundAnchorB,
          ratio: j.ratio,
          length: j.length,
        );
      }
      return j;
    }).toList();
    _scene = _scene.copyWith(bodies: updatedBodies, joints: updatedJoints);
    return true;
  }

  /// Live lever arm lengths and torques for the lever scenario HUD & ruler overlay.
  LeverArmSnapshot? getLeverArmSnapshot() {
    if (_scene.category != 'lever') return null;
    final beamBody = _bodies['beam'];
    final beamSpec = _specs['beam'];
    if (beamBody == null || beamSpec == null) return null;

    final g = _scene.world.gravity;
    String? leftId;
    String? rightId;
    double leftArm = 0.0;
    double rightArm = 0.0;
    double leftTorque = 0.0;
    double rightTorque = 0.0;

    for (final entry in _bodies.entries) {
      final id = entry.key;
      final body = entry.value;
      if (id == 'beam' || body.bodyType != BodyType.dynamic) continue;
      final spec = _specs[id];
      final mass = spec?.mass ?? body.mass;
      final localX = beamBody.localPoint(body.position).x;
      if (localX < 0) {
        leftId ??= id;
        final arm = localX.abs();
        leftArm = math.max(leftArm, arm);
        leftTorque += arm * mass * g;
      } else {
        rightId ??= id;
        final arm = localX.abs();
        rightArm = math.max(rightArm, arm);
        rightTorque += arm * mass * g;
      }
    }

    return LeverArmSnapshot(
      beamPosition: Vector2.copy(beamBody.position),
      beamAngle: beamBody.angle,
      beamHalfWidth: beamSpec.width / 2.0,
      beamHalfHeight: beamSpec.height / 2.0,
      leftWeightId: leftId,
      rightWeightId: rightId,
      leftArmM: leftArm,
      rightArmM: rightArm,
      leftTorqueNm: leftTorque,
      rightTorqueNm: rightTorque,
      slidingWeightId: _slidingLeverWeightId,
    );
  }

  /// Live momentum & kinetic-energy conservation metrics for the collision scenario HUD.
  CollisionMetrics? getCollisionMetrics() {
    if (_scene.category != 'collision') return null;
    double currentP = 0.0;
    double currentEk = 0.0;
    double restitution = 1.0;
    bool foundDynamic = false;

    for (final entry in _bodies.entries) {
      final body = entry.value;
      if (body.bodyType != BodyType.dynamic) continue;
      final spec = _specs[entry.key];
      if (!foundDynamic && spec != null) {
        restitution = spec.restitution;
        foundDynamic = true;
      }
      final m = body.mass;
      currentP += m * body.linearVelocity.x;
      currentEk += 0.5 * m * body.linearVelocity.length2;
    }

    return CollisionMetrics(
      initialMomentum: _initialMomentumX,
      currentMomentum: currentP,
      initialKineticEnergy: _initialKineticEnergy,
      currentKineticEnergy: currentEk,
      restitution: restitution,
    );
  }

  // --- Render Snapshots & Telemetry ---

  List<BodySnapshot> getBodySnapshots() {
    final result = <BodySnapshot>[];
    final g = _scene.world.gravity;

    for (final entry in _bodies.entries) {
      final id = entry.key;
      final body = entry.value;
      final spec = _specs[id]!;
      final vel = Vector2.copy(body.linearVelocity);
      final acc = Vector2.copy(_accelerations[id] ?? Vector2.zero());
      final m = body.bodyType == BodyType.dynamic ? body.mass : 0.0;

      final worldVerts = <Vector2>[];
      if (body.fixtures.isNotEmpty) {
        final shape = body.fixtures.first.shape;
        if (shape is PolygonShape) {
          for (final v in shape.vertices) {
            worldVerts.add(body.worldPoint(v));
          }
        }
      }

      final speedSq = vel.length2;
      final ek = 0.5 * m * speedSq;
      final ep = m * g * math.max(0.0, body.position.y + 3.4);
      final decomposition = body.bodyType == BodyType.dynamic && m > 0
          ? _computeForceDecomposition(body, spec, m, g)
          : null;

      result.add(
        BodySnapshot(
          spec: spec,
          position: Vector2.copy(body.position),
          angle: body.angle,
          velocity: vel,
          acceleration: acc,
          gravityForce: Vector2(0, -m * g),
          netForce: acc * m,
          decomposition: decomposition,
          worldVertices: worldVerts,
          kineticEnergy: ek,
          potentialEnergy: ep,
        ),
      );
    }
    return result;
  }

  ForceDecomposition? _computeForceDecomposition(
    Body body,
    PhysicsBody spec,
    double m,
    double g,
  ) {
    switch (_scene.category) {
      case 'inclined_plane':
        final ramp = _firstOrNull(
          _scene.bodies.where((b) => b.bodyType == 'static' && b.shape == 'polygon'),
        );
        if (ramp == null) return null;
        final geom = _computeRampGeometry(ramp);
        final rampRight = ramp.x + geom.width / 2.0;
        // Show ramp decomposition while the block is on/near the inclined slope
        if (body.position.x > rampRight + 0.35 || body.position.y <= ramp.y + 0.12) {
          return null;
        }
        final theta = geom.thetaRad;
        final uSlope = Vector2(math.cos(theta), -math.sin(theta));
        final nUp = Vector2(math.sin(theta), math.cos(theta));

        final gParallelMag = m * g * math.sin(theta);
        final gPerpMag = m * g * math.cos(theta);
        final gParallel = uSlope * gParallelMag;
        final gPerp = -nUp * gPerpMag;
        final normal = nUp * gPerpMag;

        final mu = spec.friction.clamp(0.0, 2.0);
        final maxFriction = mu * gPerpMag;
        final vAlong = body.linearVelocity.dot(uSlope);
        Vector2 frictionVec;
        if (vAlong > 0.05) {
          frictionVec = -uSlope * maxFriction;
        } else if (vAlong < -0.05) {
          frictionVec = uSlope * maxFriction;
        } else {
          frictionVec = -uSlope * math.min(gParallelMag, maxFriction);
        }

        return ForceDecomposition(
          axisA: gParallel,
          axisB: gPerp,
          axisALabel: 'G∥',
          axisBLabel: 'G⊥',
          angleRad: theta,
          reactionForces: [
            ForceVectorSpec(symbol: 'N', force: normal, kind: 'normal'),
            if (frictionVec.length > 0.08)
              ForceVectorSpec(symbol: 'f', force: frictionVec, kind: 'friction'),
          ],
        );

      case 'pendulum':
        final joint = _firstOrNull(
          _scene.joints.where((j) => j.type == 'distance' && j.bodyB == spec.id),
        );
        if (joint == null) return null;
        final pivotBody = _bodies[joint.bodyA];
        if (pivotBody == null) return null;
        final pivotPt = pivotBody.worldPoint(
          Vector2(joint.anchorA[0], joint.anchorA[1]),
        );
        final rVec = body.position - pivotPt;
        final rLen = rVec.length;
        if (rLen < 0.2) return null;

        final rOut = rVec / rLen;
        final rIn = -rOut;
        final gVec = Vector2(0, -m * g);
        final gRadMag = gVec.dot(rOut);
        final gRad = rOut * gRadMag;
        final gTan = gVec - gRad;
        final phi = math.acos((-rOut.y).clamp(-1.0, 1.0));
        final tMag = math.max(0.0, gRadMag + m * body.linearVelocity.length2 / rLen);

        return ForceDecomposition(
          axisA: gTan,
          axisB: gRad,
          axisALabel: 'G_t',
          axisBLabel: 'G_r',
          angleRad: phi,
          reactionForces: [
            ForceVectorSpec(symbol: 'T', force: rIn * tMag, kind: 'tension'),
          ],
        );

      case 'pulley':
        final dynamics = _scene.bodies.where((b) => b.bodyType == 'dynamic').toList();
        if (dynamics.length < 2) return null;
        final mA = dynamics[0].mass;
        final mB = dynamics[1].mass;
        final sum = mA + mB;
        if (sum <= 0) return null;
        final tMag = 2.0 * mA * mB * g / sum;
        return ForceDecomposition(
          reactionForces: [
            ForceVectorSpec(symbol: 'T', force: Vector2(0, tMag), kind: 'tension'),
          ],
        );

      case 'spring':
        final joint = _firstOrNull(
          _scene.joints.where((j) => j.type == 'spring' && j.bodyB == spec.id),
        );
        if (joint == null) return null;
        final anchorBody = _bodies[joint.bodyA];
        if (anchorBody == null) return null;
        final pA = anchorBody.worldPoint(
          Vector2(joint.anchorA[0], joint.anchorA[1]),
        );
        final pB = body.worldPoint(Vector2(joint.anchorB[0], joint.anchorB[1]));
        final delta = pB - pA;
        final dist = delta.length;
        if (dist < 1e-4) return null;
        final k = joint.ratio > 0 ? joint.ratio : 25.0;
        final restLen =
            (joint.length != null && joint.length! > 0.1) ? joint.length! : 1.8;
        final elasticForce = (delta / dist) * (-k * (dist - restLen));
        return ForceDecomposition(
          reactionForces: [
            ForceVectorSpec(symbol: 'F_弹', force: elasticForce, kind: 'tension'),
          ],
        );

      default:
        return null;
    }
  }

  /// Analytical parabola guide points for the projectile scenario.
  List<Vector2> computeTheoreticalParabola() {
    if (_scene.category != 'projectile') return const [];
    final proj = _firstOrNull(_scene.bodies.where((b) => b.bodyType == 'dynamic'));
    if (proj == null) return const [];
    final ground = _firstOrNull(_scene.bodies.where((b) => b.id == 'ground'));
    final groundTopY = ground != null ? (ground.y + ground.height / 2.0) : -2.02;
    final g = _scene.world.gravity;
    if (g <= 0.05) return const [];

    final h0 = math.max(0.0, (proj.y - proj.radius) - groundTopY);
    final disc = proj.vy * proj.vy + 2.0 * g * h0;
    final totalT = (proj.vy + math.sqrt(math.max(0.0, disc))) / g;
    if (totalT <= 0.02) return const [];

    const steps = 36;
    final pts = <Vector2>[];
    for (var i = 0; i <= steps; i++) {
      final t = totalT * (i / steps);
      final x = proj.x + proj.vx * t;
      final y = proj.y + proj.vy * t - 0.5 * g * t * t;
      pts.add(Vector2(x, y));
    }
    return pts;
  }

  /// Static equilibrium center-Y for the vertical spring oscillator.
  double? get springEquilibriumY {
    if (_scene.category != 'spring') return null;
    final joint = _firstOrNull(_scene.joints.where((j) => j.type == 'spring'));
    if (joint == null) return null;
    final anchor = _firstOrNull(_scene.bodies.where((b) => b.id == joint.bodyA));
    final osc = _firstOrNull(_scene.bodies.where((b) => b.id == joint.bodyB));
    if (anchor == null || osc == null) return null;
    final k = joint.ratio > 0 ? joint.ratio : 25.0;
    final restLen = (joint.length != null && joint.length! > 0.1) ? joint.length! : 1.8;
    final anchorY = anchor.y + joint.anchorA[1];
    final eqStretch = _scene.world.gravity > 0 ? (osc.mass * _scene.world.gravity / k) : 0.0;
    return anchorY - restLen - eqStretch - joint.anchorB[1];
  }

  List<JointSnapshot> getJointSnapshots() {
    final result = <JointSnapshot>[];
    for (final j in _scene.joints) {
      final bodyA = _bodies[j.bodyA];
      final bodyB = _bodies[j.bodyB];
      if (bodyA == null || bodyB == null) continue;

      final anchorA = bodyA.worldPoint(Vector2(j.anchorA[0], j.anchorA[1]));
      final anchorB = bodyB.worldPoint(Vector2(j.anchorB[0], j.anchorB[1]));
      final gaA = j.groundAnchorA != null
          ? Vector2(j.groundAnchorA![0], j.groundAnchorA![1])
          : null;
      final gaB = j.groundAnchorB != null
          ? Vector2(j.groundAnchorB![0], j.groundAnchorB![1])
          : null;

      result.add(
        JointSnapshot(
          spec: j,
          anchorA: anchorA,
          anchorB: anchorB,
          groundAnchorA: gaA,
          groundAnchorB: gaB,
        ),
      );
    }
    return result;
  }

  /// Analytical formula reference value for comparing theory vs Box2D telemetry.
  String? get theoreticalHint {
    final g = _scene.world.gravity;
    switch (_scene.category) {
      case 'inclined_plane':
        final ramp = _firstOrNull(_scene.bodies.where((b) => b.bodyType == 'static'));
        final block = _firstOrNull(_scene.bodies.where((b) => b.bodyType == 'dynamic'));
        if (ramp == null || block == null) return null;
        final theta = ramp.angleDeg.clamp(5.0, 65.0) * math.pi / 180.0;
        final rawA = g * (math.sin(theta) - block.friction * math.cos(theta));
        final a = math.max(0.0, rawA);
        final status = rawA <= 1e-4 ? '（静摩擦平衡）' : '';
        return '理论加速度 a = ${a.toStringAsFixed(2)} m/s²$status · 临界 μ = ${math.tan(theta).toStringAsFixed(2)}';
      case 'pulley':
        final dynamics = _scene.bodies.where((b) => b.bodyType == 'dynamic').toList();
        if (dynamics.length < 2) return null;
        final mA = dynamics[0].mass;
        final mB = dynamics[1].mass;
        final sum = mA + mB;
        if (sum <= 0) return null;
        final a = (mB - mA).abs() * g / sum;
        final tension = 2.0 * mA * mB * g / sum;
        return '理论加速度 a = ${a.toStringAsFixed(2)} m/s² · 绳张力 T = ${tension.toStringAsFixed(1)} N';
      case 'pendulum':
        final j = _firstOrNull(_scene.joints.where((j) => j.type == 'distance'));
        if (j?.length == null || g <= 0) return null;
        final period = 2.0 * math.pi * math.sqrt(j!.length! / g);
        return '理论小角度周期 T = ${period.toStringAsFixed(2)} s (L = ${j.length!.toStringAsFixed(1)}m)';
      case 'collision':
        final dynamics = _scene.bodies.where((b) => b.bodyType == 'dynamic').toList();
        if (dynamics.length < 2) return null;
        final b1 = dynamics[0];
        final b2 = dynamics[1];
        final sum = b1.mass + b2.mass;
        if (sum <= 0) return null;
        final e = b1.restitution.clamp(0.0, 1.0);
        final v1p = (b1.mass * b1.vx + b2.mass * b2.vx - b2.mass * e * (b1.vx - b2.vx)) / sum;
        final v2p = (b1.mass * b1.vx + b2.mass * b2.vx + b1.mass * e * (b1.vx - b2.vx)) / sum;
        return "理论碰后 v₁' = ${v1p.toStringAsFixed(2)} m/s · v₂' = ${v2p.toStringAsFixed(2)} m/s";
      case 'lever':
        final lever = getLeverArmSnapshot();
        if (lever != null) {
          final dir = lever.isBalanced
              ? '平衡'
              : (lever.netTorqueNm > 0 ? '向左倾斜' : '向右倾斜');
          return 'L₁=${lever.leftArmM.toStringAsFixed(2)}m · L₂=${lever.rightArmM.toStringAsFixed(2)}m · 净力矩 τ=${lever.netTorqueNm.abs().toStringAsFixed(1)} N·m ($dir)';
        }
        final beam = _firstOrNull(_scene.bodies.where((b) => b.id == 'beam'));
        final pivotX = beam?.x ?? 0.0;
        double netTorque = 0.0;
        for (final b in _scene.bodies) {
          if (b.bodyType == 'dynamic' && b.id != 'beam') {
            netTorque += (pivotX - b.x) * b.mass * g;
          }
        }
        final dir = netTorque.abs() < 0.2
            ? '平衡'
            : (netTorque > 0 ? '向左倾斜' : '向右倾斜');
        return '净力矩 τ = ${netTorque.abs().toStringAsFixed(1)} N·m ($dir)';
      case 'projectile':
        final proj = _firstOrNull(_scene.bodies.where((b) => b.bodyType == 'dynamic'));
        if (proj == null || g <= 0.05) return null;
        final ground = _firstOrNull(_scene.bodies.where((b) => b.id == 'ground'));
        final groundTopY = ground != null ? (ground.y + ground.height / 2.0) : -2.02;
        final h0 = math.max(0.0, (proj.y - proj.radius) - groundTopY);
        final tFlight = (proj.vy + math.sqrt(math.max(0.0, proj.vy * proj.vy + 2 * g * h0))) / g;
        final range = proj.vx * tFlight;
        final hMax = h0 + (proj.vy > 0 ? (proj.vy * proj.vy) / (2 * g) : 0.0);
        return '理论射程 R = ${range.toStringAsFixed(2)} m · 最大高度 H = ${hMax.toStringAsFixed(2)} m · 飞行 ${tFlight.toStringAsFixed(2)} s';
      case 'spring':
        final joint = _firstOrNull(_scene.joints.where((j) => j.type == 'spring'));
        final osc = _firstOrNull(_scene.bodies.where((b) => b.id == 'oscillator'));
        if (joint == null || osc == null || joint.ratio <= 0 || osc.mass <= 0) {
          return null;
        }
        final k = joint.ratio;
        final period = 2.0 * math.pi * math.sqrt(osc.mass / k);
        final eqStretch = g > 0 ? (osc.mass * g / k) : 0.0;
        return '理论周期 T = ${period.toStringAsFixed(2)} s · 平衡伸长 Δx = ${eqStretch.toStringAsFixed(2)} m';
      default:
        return null;
    }
  }

  Map<String, dynamic> buildTelemetry() {
    final snapshots = getBodySnapshots();
    final dynamicBodies =
        snapshots.where((s) => s.spec.bodyType == 'dynamic').toList();

    double totalEk = 0.0;
    double totalEp = 0.0;
    final bodiesMap = <String, dynamic>{};

    for (final b in dynamicBodies) {
      totalEk += b.kineticEnergy;
      totalEp += b.potentialEnergy;
      bodiesMap[b.spec.id] = {
        'label': b.spec.label,
        'mass_kg': double.parse(b.spec.mass.toStringAsFixed(2)),
        'speed_ms': double.parse(b.velocity.length.toStringAsFixed(2)),
        'vx_ms': double.parse(b.velocity.x.toStringAsFixed(2)),
        'vy_ms': double.parse(b.velocity.y.toStringAsFixed(2)),
        'accel_ms2': double.parse(b.acceleration.length.toStringAsFixed(2)),
      };
    }

    final primary = dynamicBodies.isNotEmpty ? dynamicBodies.first : null;
    return {
      'time_s': double.parse(elapsedTime.toStringAsFixed(2)),
      'gravity_ms2': _scene.world.gravity,
      'primary_speed_ms': primary != null
          ? double.parse(primary.velocity.length.toStringAsFixed(2))
          : 0.0,
      'primary_accel_ms2': primary != null
          ? double.parse(primary.acceleration.length.toStringAsFixed(2))
          : 0.0,
      'kinetic_energy_j': double.parse(totalEk.toStringAsFixed(2)),
      'potential_energy_j': double.parse(totalEp.toStringAsFixed(2)),
      'bodies': bodiesMap,
    };
  }

  T? _firstOrNull<T>(Iterable<T> items) => items.isEmpty ? null : items.first;

  String _replaceParenNumber(String label, String replacement) {
    if (label.contains('(') && label.contains(')')) {
      return label.replaceAll(RegExp(r'\([^)]*\)'), '($replacement)');
    }
    return '$label ($replacement)';
  }

  String _fmt(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
}
