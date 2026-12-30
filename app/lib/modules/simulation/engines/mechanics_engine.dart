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

  // Backend motion.py compatibility (real-meter -> stage-unit display scale &
  // synthesized runtime joints kept out of serialized _scene.joints).
  double _motionScale = 1.0;
  double _motionProjectileStartX = 0.0;
  double _motionProjectileStartY = 0.0;
  double _motionProjectileGroundY = -2.2;
  bool _motionSpringHorizontal = false;
  List<PhysicsJoint> _activeJoints = const [];

  double elapsedTime = 0.0;
  double timeScale = 1.0;
  bool isRunning = true;

  MechanicsEngine(PhysicsSceneDSL initialScene) : _scene = initialScene {
    _rebuildWorld();
  }

  PhysicsSceneDSL get scene => _scene;
  bool get hasGhostBaseline => ghostBaseline != null;
  bool get isSlidingLeverWeight => _slidingLeverWeightId != null;
  double get displayScalePerMeter => _motionScale;
  bool get _isBackendMotionProjectile =>
      _scene.category == 'projectile' && _scene.motion != null;
  bool get _isBackendMotionSpring =>
      _scene.category == 'spring' && _scene.motion != null;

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
      case 'belt_speed':
        return 'v₀';
      case 'liquid_density':
        return 'ρ';
      case 'focal_length':
        return 'f';
      case 'force_mag':
        return 'F';
      case 'height_m':
        return 'h';
      case 'mass_kg':
        return 'm';
      case 'stiffness':
      case 'stiffness_n_m':
        return 'k';
      case 'amplitude_m':
        return 'A';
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
    Map<String, dynamic>? updatedMotion = _scene.motion != null
        ? Map<String, dynamic>.from(_scene.motion!)
        : null;

    if (control.property == 'gravity' || control.targetId == 'world') {
      updatedWorld = _scene.world.copyWith(gravity: newValue);
    } else if (control.targetId == 'motion' ||
        control.property == 'height_m' ||
        control.property == 'speed_ms' ||
        control.property == 'mass_kg' ||
        control.property == 'stiffness_n_m' ||
        control.property == 'amplitude_m') {
      updatedMotion ??= <String, dynamic>{};
      updatedMotion[control.property] = newValue;
      // Keep serialized body fields consistent with backend motion.py
      if (_scene.category == 'projectile') {
        final h = (updatedMotion['height_m'] as num?)?.toDouble() ?? 5.0;
        final v0 = (updatedMotion['speed_ms'] as num?)?.toDouble() ?? 6.0;
        final dirSign = (updatedMotion['direction'] as String? ?? 'right') == 'left'
            ? -1.0
            : 1.0;
        updatedBodies = _scene.bodies.map((b) {
          if (b.bodyType == 'dynamic') {
            return b.copyWith(y: h, vx: dirSign * v0, vy: 0.0);
          }
          return b;
        }).toList();
      } else if (_scene.category == 'spring') {
        final m = (updatedMotion['mass_kg'] as num?)?.toDouble() ?? 1.0;
        final k = (updatedMotion['stiffness_n_m'] as num?)?.toDouble() ?? 40.0;
        final amp = (updatedMotion['amplitude_m'] as num?)?.toDouble() ?? 0.1;
        final initState = _computeBackendSpringInitialState(
          updatedMotion,
          _scene.exam,
        );
        updatedBodies = _scene.bodies.map((b) {
          if (b.bodyType == 'dynamic') {
            return b.copyWith(
              mass: m,
              x: initState.worldX,
              y: initState.worldY,
              vx: initState.worldVx,
              vy: initState.worldVy,
            );
          }
          return b;
        }).toList();
        // Silence unused warnings while keeping formula check readable
        assert(k > 0 && amp >= 0);
      }
    } else if (control.property == 'force_mag') {
      updatedJoints = _scene.joints.map((j) {
        if (j.id == control.targetId || j.type == 'force') {
          final curFx = j.anchorA[0];
          final curFy = j.anchorA[1];
          final curMag = math.sqrt(curFx * curFx + curFy * curFy);
          final ux = curMag > 1e-4 ? curFx / curMag : 1.0;
          final uy = curMag > 1e-4 ? curFy / curMag : 0.0;
          return PhysicsJoint(
            id: j.id,
            type: j.type,
            bodyA: j.bodyA,
            bodyB: j.bodyB,
            anchorA: [ux * newValue, uy * newValue],
            anchorB: j.anchorB,
            groundAnchorA: j.groundAnchorA,
            groundAnchorB: j.groundAnchorB,
            ratio: newValue > 0 ? newValue : 1.0,
            length: j.length,
          );
        }
        return j;
      }).toList();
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
          case 'belt_speed':
            return b.copyWith(vx: newValue);
          case 'ey':
            return b.copyWith(vy: newValue);
          case 'bz':
          case 'liquid_density':
            return b.copyWith(angleDeg: newValue);
          case 'focal_length':
            return b.copyWith(radius: newValue);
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
      motion: updatedMotion,
    );
    if (!_isBackendMotionSpring) {
      _activeJoints = _scene.joints;
    }

    // Live in-place update for gravity/stiffness/mass in pendulum/lever/spring, or clean rebuild
    // when geometry/initial conditions (angle, friction, vx, launch_speed, restitution, length, motion) change.
    if (control.property == 'gravity' && !_isBackendMotionProjectile) {
      _world.gravity = Vector2(0, -newValue);
      for (final body in _bodies.values) {
        body.setAwake(true);
      }
    } else if (control.property == 'force_mag') {
      updatedJoints = _scene.joints.map((j) {
        if (j.id == control.targetId || j.type == 'force') {
          final curFx = j.anchorA[0];
          final curFy = j.anchorA[1];
          final curMag = math.sqrt(curFx * curFx + curFy * curFy);
          final ux = curMag > 1e-4 ? curFx / curMag : 1.0;
          final uy = curMag > 1e-4 ? curFy / curMag : 0.0;
          return PhysicsJoint(
            id: j.id,
            type: j.type,
            bodyA: j.bodyA,
            bodyB: j.bodyB,
            anchorA: [ux * newValue, uy * newValue],
            anchorB: j.anchorB,
            groundAnchorA: j.groundAnchorA,
            groundAnchorB: j.groundAnchorB,
            ratio: newValue > 0 ? newValue : 1.0,
            length: j.length,
          );
        }
        return j;
      }).toList();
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

  ({
    double worldX,
    double worldY,
    double worldVx,
    double worldVy,
    bool horizontal,
    double mass,
    double stiffness,
    double amplitude,
  }) _computeBackendSpringInitialState(
    Map<String, dynamic> motion,
    Map<String, dynamic>? exam,
  ) {
    final m = math.max(1e-4, (motion['mass_kg'] as num?)?.toDouble() ?? 1.0);
    final k = math.max(1e-4, (motion['stiffness_n_m'] as num?)?.toDouble() ?? 40.0);
    final amp = math.max(1e-4, (motion['amplitude_m'] as num?)?.toDouble() ?? 0.1);
    final axis = motion['axis'] as String? ?? 'horizontal';
    final horizontal = axis == 'horizontal';
    final startSign = (motion['start'] as String? ?? 'positive') == 'negative'
        ? -1.0
        : 1.0;
    final graphStart = exam?['graph_start'] as String? ?? '';
    final posAxis =
        exam?['positive_axis'] as String? ?? (horizontal ? 'right' : 'down');

    final omega = math.sqrt(k / m);
    final signedAmp = amp * startSign;
    final x0 = graphStart.startsWith('cross_') ? 0.0 : signedAmp;
    final v0 = graphStart.startsWith('cross_') ? signedAmp * omega : 0.0;

    if (horizontal) {
      final axisDir = posAxis == 'left' ? -1.0 : 1.0;
      return (
        worldX: axisDir * x0,
        worldY: 0.0,
        worldVx: axisDir * v0,
        worldVy: 0.0,
        horizontal: true,
        mass: m,
        stiffness: k,
        amplitude: amp,
      );
    }
    final axisDir = posAxis == 'up' ? 1.0 : -1.0;
    return (
      worldX: 0.0,
      worldY: axisDir * x0,
      worldVx: 0.0,
      worldVy: axisDir * v0,
      horizontal: false,
      mass: m,
      stiffness: k,
      amplitude: amp,
    );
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
    _motionScale = 1.0;
    _motionSpringHorizontal = false;
    _activeJoints = _scene.joints;
    elapsedTime = 0.0;

    // Hidden static anchor body for MouseJoint dragging & invisible safety borders
    _groundAnchor = _world.createBody(BodyDef(type: BodyType.static));

    if (_isBackendMotionProjectile) {
      _buildBackendMotionProjectileWorld();
      return;
    }
    if (_isBackendMotionSpring) {
      _buildBackendMotionSpringWorld();
      return;
    }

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
      final isFieldZone = spec.id.startsWith('field_e') ||
          spec.id.startsWith('field_b') ||
          spec.id.startsWith('liquid') ||
          spec.id.startsWith('mirror') ||
          spec.id.startsWith('lens') ||
          spec.id.startsWith('light');
      final isChargedParticle = spec.id.startsWith('particle');
      final isConveyorBelt = spec.id.startsWith('conveyor');
      final isArcTrack = spec.id.startsWith('arc_track');
      final isOpticalObj = spec.id.startsWith('light');

      // Ramp polygon vertices already encode slope angle; dynamic block rotates by -angleDeg
      // to sit parallel to a left-high, right-low wedge. Charged particles store signed charge in angleDeg.
      double initialAngleRad = 0.0;
      if (!isRampPolygon &&
          !isFulcrumPolygon &&
          !isChargedParticle &&
          !isArcTrack &&
          !spec.id.startsWith('field_b') &&
          !spec.id.startsWith('liquid') &&
          !spec.id.startsWith('lens')) {
        if (_scene.category == 'inclined_plane' && bodyType == BodyType.dynamic) {
          initialAngleRad = -spec.angleDeg * math.pi / 180.0;
        } else {
          initialAngleRad = spec.angleDeg * math.pi / 180.0;
        }
      }

      final isZeroDamping = _scene.category == 'pendulum' ||
          _scene.category == 'collision' ||
          _scene.category == 'projectile' ||
          isChargedParticle;
      final bodyDef = BodyDef(
        type: bodyType,
        position: Vector2(spec.x, spec.y),
        angle: initialAngleRad,
        linearVelocity: (bodyType == BodyType.static || isFieldZone)
            ? Vector2.zero()
            : Vector2(spec.vx, spec.vy),
        linearDamping: isOpticalObj
            ? 8.0
            : (isZeroDamping ? 0.0 : (_scene.category == 'spring' ? 0.015 : 0.01)),
        angularDamping: isZeroDamping ? 0.0 : (_scene.category == 'spring' ? 0.2 : 0.02),
        fixedRotation: (_scene.category == 'pulley' ||
                _scene.category == 'collision' ||
                _scene.category == 'spring' ||
                isChargedParticle ||
                isOpticalObj) &&
            bodyType == BodyType.dynamic,
      );

      final body = _world.createBody(bodyDef);
      if (isArcTrack) {
        final r = math.max(0.5, spec.radius);
        final startRad = spec.width * math.pi / 180.0;
        final endRad = spec.height * math.pi / 180.0;
        const segments = 24;
        for (var i = 0; i < segments; i++) {
          final a1 = startRad + (endRad - startRad) * (i / segments);
          final a2 = startRad + (endRad - startRad) * ((i + 1) / segments);
          final edge = EdgeShape()
            ..set(
              Vector2(math.cos(a1) * r, math.sin(a1) * r),
              Vector2(math.cos(a2) * r, math.sin(a2) * r),
            );
          body.createFixture(
            FixtureDef(
              edge,
              friction: spec.friction,
              restitution: spec.restitution,
            ),
          );
        }
      } else {
        final shape = _buildShape(spec, isRampPolygon, isFulcrumPolygon);
        final area = _estimateArea(spec);
        final density = (bodyType == BodyType.dynamic && spec.mass > 0)
            ? (spec.mass / area)
            : 0.0;

        final fixtureDef = FixtureDef(
          shape,
          density: density,
          // Conveyor belt friction is solved analytically in _applyAtomicForces
          friction: isConveyorBelt ? 0.0 : spec.friction,
          restitution: spec.restitution,
          isSensor: isFieldZone,
        );
        body.createFixture(fixtureDef);
      }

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

  /// Adapts backend `motion.py` projectile scenes (arbitrary real-world height_m & speed_ms)
  /// onto the 10.6 × 7.8 stage via uniform spatial scaling so flight time is physically exact.
  void _buildBackendMotionProjectileWorld() {
    final motion = _scene.motion!;
    final h = math.max(0.05, (motion['height_m'] as num?)?.toDouble() ?? 5.0);
    final v0 = math.max(0.05, (motion['speed_ms'] as num?)?.toDouble() ?? 6.0);
    final dirRight = (motion['direction'] as String? ?? 'right') != 'left';
    final g = _scene.world.gravity > 0.05 ? _scene.world.gravity : 9.8;

    final tFlight = math.sqrt(2.0 * h / g);
    final range = v0 * tFlight;
    _motionScale =
        math.min(4.2 / math.max(h, 0.2), 7.2 / math.max(range, 0.4)).clamp(0.02, 4.0);

    _world = World(Vector2(0, -g * _motionScale));
    _groundAnchor = _world.createBody(BodyDef(type: BodyType.static));
    _addSafetyBoundaries();

    const groundCenterY = -2.4;
    const groundHeight = 0.4;
    _motionProjectileGroundY = groundCenterY + groundHeight / 2.0; // -2.2
    const ballRadius = 0.26;
    final hStage = h * _motionScale;
    final rStage = range * _motionScale;
    _motionProjectileStartX = dirRight ? (-rStage / 2.0) : (rStage / 2.0);
    _motionProjectileStartY = _motionProjectileGroundY + ballRadius + hStage;

    final groundSpec = const PhysicsBody(
      id: '_motion_ground',
      label: '水平地面',
      shape: 'box',
      bodyType: 'static',
      x: 0.0,
      y: groundCenterY,
      width: 9.8,
      height: groundHeight,
      mass: 0.0,
      friction: 0.4,
      restitution: 0.15,
      color: '#64748B',
    );
    _createRuntimeBody(groundSpec, isZeroDamping: false);

    final rawBall = _firstOrNull(_scene.bodies.where((b) => b.bodyType == 'dynamic'));
    final ballSpec = PhysicsBody(
      id: rawBall?.id ?? 'ball',
      label: rawBall?.label ?? '质点',
      shape: 'circle',
      bodyType: 'dynamic',
      x: _motionProjectileStartX,
      y: _motionProjectileStartY,
      radius: ballRadius,
      mass: (rawBall != null && rawBall.mass > 0) ? rawBall.mass : 1.0,
      friction: 0.2,
      restitution: 0.15,
      vx: (dirRight ? v0 : -v0) * _motionScale,
      vy: 0.0,
      color: rawBall?.color ?? '#3B82F6',
    );
    _createRuntimeBody(ballSpec, isZeroDamping: true);
  }

  /// Adapts backend `motion.py` ideal SHM spring scenes (horizontal or vertical,
  /// arbitrary amplitude_m & stiffness_n_m) with a synthesized helical spring anchor.
  void _buildBackendMotionSpringWorld() {
    final init = _computeBackendSpringInitialState(_scene.motion!, _scene.exam);
    _motionSpringHorizontal = init.horizontal;
    _motionScale = (1.65 / math.max(init.amplitude, 0.005)).clamp(0.4, 25.0);

    // Ideal SHM around equilibrium (0, 0) -> zero net gravity bias & zero damping
    _world = World(Vector2.zero());
    _groundAnchor = _world.createBody(BodyDef(type: BodyType.static));

    final rawOsc = _firstOrNull(_scene.bodies.where((b) => b.bodyType == 'dynamic'));
    final oscId = rawOsc?.id ?? 'block';
    const blockSize = 0.76;

    if (init.horizontal) {
      const anchorSpec = PhysicsBody(
        id: '_motion_anchor',
        label: '固定端',
        shape: 'box',
        bodyType: 'static',
        x: -3.6,
        y: 0.0,
        width: 0.35,
        height: 2.0,
        mass: 0.0,
        color: '#64748B',
      );
      _createRuntimeBody(anchorSpec, isZeroDamping: true);

      const trackSpec = PhysicsBody(
        id: '_motion_track',
        label: '光滑水平轨道',
        shape: 'box',
        bodyType: 'static',
        x: 0.0,
        y: -0.52,
        width: 7.5,
        height: 0.18,
        mass: 0.0,
        friction: 0.0,
        color: '#475569',
      );
      _createRuntimeBody(trackSpec, isZeroDamping: true);
    } else {
      const anchorSpec = PhysicsBody(
        id: '_motion_anchor',
        label: '固定端',
        shape: 'box',
        bodyType: 'static',
        x: 0.0,
        y: 2.9,
        width: 3.0,
        height: 0.26,
        mass: 0.0,
        color: '#64748B',
      );
      _createRuntimeBody(anchorSpec, isZeroDamping: true);
    }

    final oscSpec = PhysicsBody(
      id: oscId,
      label: rawOsc?.label ?? '振子',
      shape: 'box',
      bodyType: 'dynamic',
      x: init.worldX * _motionScale,
      y: init.worldY * _motionScale,
      width: blockSize,
      height: blockSize,
      mass: init.mass,
      friction: 0.0,
      restitution: 0.0,
      vx: init.worldVx * _motionScale,
      vy: init.worldVy * _motionScale,
      color: rawOsc?.color ?? '#3B82F6',
    );
    _createRuntimeBody(oscSpec, isZeroDamping: true, fixedRotation: true);

    final restLen = init.horizontal
        ? (3.6 - 0.175 - blockSize / 2.0)
        : (2.9 - 0.13 - blockSize / 2.0);
    _activeJoints = [
      PhysicsJoint(
        id: '_motion_spring_joint',
        type: 'spring',
        bodyA: '_motion_anchor',
        bodyB: oscId,
        anchorA: init.horizontal ? const [0.175, 0.0] : const [0.0, -0.13],
        anchorB: init.horizontal
            ? const [-blockSize / 2.0, 0.0]
            : const [0.0, blockSize / 2.0],
        ratio: init.stiffness,
        length: restLen,
      ),
    ];
  }

  void _createRuntimeBody(
    PhysicsBody spec, {
    required bool isZeroDamping,
    bool fixedRotation = false,
  }) {
    _specs[spec.id] = spec;
    final bodyType = switch (spec.bodyType) {
      'static' => BodyType.static,
      'kinematic' => BodyType.kinematic,
      _ => BodyType.dynamic,
    };
    final body = _world.createBody(
      BodyDef(
        type: bodyType,
        position: Vector2(spec.x, spec.y),
        linearVelocity: Vector2(spec.vx, spec.vy),
        linearDamping: isZeroDamping ? 0.0 : 0.01,
        angularDamping: isZeroDamping ? 0.0 : 0.02,
        fixedRotation: fixedRotation && bodyType == BodyType.dynamic,
      ),
    );
    final shape = _buildShape(spec, false, false);
    final area = _estimateArea(spec);
    final density = (bodyType == BodyType.dynamic && spec.mass > 0)
        ? (spec.mass / area)
        : 0.0;
    body.createFixture(
      FixtureDef(
        shape,
        density: density,
        friction: spec.friction,
        restitution: spec.restitution,
      ),
    );
    _bodies[spec.id] = body;
    _prevVelocities[spec.id] = Vector2(spec.vx, spec.vy);
    _accelerations[spec.id] = Vector2.zero();
    if (bodyType == BodyType.dynamic) {
      trails[spec.id] = [Vector2(spec.x, spec.y)];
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

    // Fixed sub-steps for crisp, stable Box2D constraint & atomic primitive force solving
    const subSteps = 4;
    final subDt = clampedDt / subSteps;
    for (var i = 0; i < subSteps; i++) {
      _applySpringForces();
      _applyAtomicForces(subDt);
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
        primarySpeed = vel.length / _motionScale;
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
    for (final j in _activeJoints) {
      if (j.type != 'spring' && j.type != 'spring_scale') continue;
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
      final damping = _isBackendMotionSpring
          ? 0.0
          : (j.type == 'spring_scale' ? 1.8 : 0.12);
      final forceMag = -k * stretch - damping * relVelAlong;
      bodyB.applyForce(dir * forceMag);
    }
  }

  /// Component-driven force solver for atomic primitives:
  /// - `const_force` (`joint.type == 'force'`)
  /// - `conveyor_belt` kinetic/static belt friction up to belt speed `vx`
  /// - `electric_field` (`F = qE`) & `magnetic_field` Lorentz force (`F = q v × B`)
  void _applyAtomicForces(double subDt) {
    final g = _scene.world.gravity;

    // 1. Constant external forces (type == 'force')
    for (final j in _activeJoints) {
      if (j.type != 'force') continue;
      final body = _bodies[j.bodyA] ?? _bodies[j.bodyB];
      if (body == null || body.bodyType != BodyType.dynamic) continue;
      body.applyForce(Vector2(j.anchorA[0], j.anchorA[1]));
    }

    // 2. Conveyor belts & electromagnetic field regions
    for (final envEntry in _specs.entries) {
      final envId = envEntry.key;
      final env = envEntry.value;

      if (envId.startsWith('conveyor')) {
        final beltAngle = env.angleDeg * math.pi / 180.0;
        final cosA = math.cos(beltAngle);
        final sinA = math.sin(beltAngle);
        final uBelt = Vector2(cosA, sinA);
        final nBelt = Vector2(-sinA, cosA);
        final halfW = env.width / 2.0;
        final halfBeltH = env.height / 2.0;
        final vBelt = env.vx;
        final mu = env.friction.clamp(0.0, 2.0);

        for (final entry in _bodies.entries) {
          final b = entry.value;
          if (b.bodyType != BodyType.dynamic) continue;
          final spec = _specs[entry.key]!;
          final halfH = spec.shape == 'circle' ? spec.radius : spec.height / 2.0;
          final rel = b.position - Vector2(env.x, env.y);
          final localX = rel.dot(uBelt);
          final localY = rel.dot(nBelt);
          final vNormal = b.linearVelocity.dot(nBelt);
          final onBelt = localX.abs() <= halfW + 0.1 &&
              ((localY - halfH) - halfBeltH).abs() <= 0.16 &&
              vNormal.abs() <= 0.55;
          if (!onBelt) continue;

          final vAlong = b.linearVelocity.dot(uBelt);
          final dv = vBelt - vAlong;
          final fMax = mu * b.mass * g * cosA.abs();
          if (fMax <= 0 || subDt <= 0) continue;
          final fNeed = b.mass * dv / subDt;
          final fApply = fNeed.clamp(-fMax, fMax);
          b.applyForce(uBelt * fApply);
        }
      } else if (envId.startsWith('liquid')) {
        final rho = env.angleDeg > 0.05 ? env.angleDeg : 4.0;
        final drag = env.friction > 0.0 ? env.friction : 1.2;
        final waterTop = env.y + env.height / 2.0;
        final waterBot = env.y - env.height / 2.0;
        final leftX = env.x - env.width / 2.0;
        final rightX = env.x + env.width / 2.0;

        for (final entry in _bodies.entries) {
          final b = entry.value;
          if (b.bodyType != BodyType.dynamic) continue;
          if (entry.key.startsWith('light')) continue;
          final spec = _specs[entry.key]!;
          if (b.position.x < leftX || b.position.x > rightX) continue;
          final halfH = spec.shape == 'circle' ? spec.radius : spec.height / 2.0;
          final overlapY = math.max(
            0.0,
            math.min(b.position.y + halfH, waterTop) -
                math.max(b.position.y - halfH, waterBot),
          );
          if (overlapY <= 0.0) continue;
          final frac = (overlapY / math.max(0.05, 2.0 * halfH)).clamp(0.0, 1.0);
          final area = _estimateArea(spec);
          final fBuoy = rho * area * frac * g;
          b.applyForce(Vector2(0.0, fBuoy));
          // Gentle viscous fluid damping so floating objects settle cleanly
          b.applyForce(-b.linearVelocity * (drag * frac * b.mass));
        }
      } else if (envId.startsWith('field_e') || envId.startsWith('field_b')) {
        final halfW = env.width / 2.0;
        final halfH = env.height / 2.0;
        for (final entry in _bodies.entries) {
          if (!entry.key.startsWith('particle')) continue;
          final b = entry.value;
          if (b.bodyType != BodyType.dynamic) continue;
          final p = b.position;
          if ((p.x - env.x).abs() > halfW || (p.y - env.y).abs() > halfH) {
            continue;
          }
          final spec = _specs[entry.key]!;
          final q = spec.angleDeg != 0.0 ? spec.angleDeg : 1.0;
          if (envId.startsWith('field_e')) {
            b.applyForce(Vector2(q * env.vx, q * env.vy));
          } else {
            // F = q (v × B), B = (0, 0, bz) -> (q * vy * bz, -q * vx * bz)
            final bz = env.angleDeg;
            final v = b.linearVelocity;
            b.applyForce(Vector2(q * v.y * bz, -q * v.x * bz));
          }
        }
      }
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
    _activeJoints = _scene.joints;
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
      final vel = Vector2.copy(body.linearVelocity) / _motionScale;
      final acc = Vector2.copy(_accelerations[id] ?? Vector2.zero()) / _motionScale;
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
      final ep = _isBackendMotionSpring
          ? 0.0
          : (_isBackendMotionProjectile
              ? m * g * math.max(0.0, (body.position.y - _motionProjectileGroundY) / _motionScale)
              : m * g * math.max(0.0, body.position.y + 3.4));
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
          gravityForce: _isBackendMotionSpring ? Vector2.zero() : Vector2(0, -m * g),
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
          _activeJoints.where((j) => j.type == 'spring' && j.bodyB == spec.id),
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
        final realStretch = (dist - restLen) / _motionScale;
        final elasticForce = (delta / dist) * (-k * realStretch);
        return ForceDecomposition(
          reactionForces: [
            ForceVectorSpec(symbol: 'F_弹', force: elasticForce, kind: 'tension'),
          ],
        );

      case 'composite':
        return _computeCompositeForceDecomposition(body, spec, m, g);

      default:
        return null;
    }
  }

  /// Component-driven force decomposition for arbitrary composite atomic scenes.
  ForceDecomposition? _computeCompositeForceDecomposition(
    Body body,
    PhysicsBody spec,
    double m,
    double g,
  ) {
    Vector2? axisA;
    Vector2? axisB;
    String? axisALabel;
    String? axisBLabel;
    double? angleRad;
    final reactions = <ForceVectorSpec>[];

    // 1. If body sits near a static ramp polygon, add orthogonal gravity decomposition + N + f
    final ramp = _firstOrNull(
      _scene.bodies.where(
        (b) => b.bodyType == 'static' && b.shape == 'polygon' && b.id.contains('ramp'),
      ),
    );
    if (ramp != null && g > 0.05) {
      final geom = _computeRampGeometry(ramp);
      final rampLeft = ramp.x - geom.width / 2.0;
      final rampRight = ramp.x + geom.width / 2.0;
      if (body.position.x >= rampLeft - 0.15 &&
          body.position.x <= rampRight + 0.3 &&
          body.position.y >= ramp.y + 0.12) {
        final theta = geom.thetaRad;
        final uSlope = Vector2(math.cos(theta), -math.sin(theta));
        final nUp = Vector2(math.sin(theta), math.cos(theta));
        final gParMag = m * g * math.sin(theta);
        final gPerpMag = m * g * math.cos(theta);
        axisA = uSlope * gParMag;
        axisB = -nUp * gPerpMag;
        axisALabel = 'G∥';
        axisBLabel = 'G⊥';
        angleRad = theta;
        reactions.add(
          ForceVectorSpec(symbol: 'N', force: nUp * gPerpMag, kind: 'normal'),
        );
        final mu = spec.friction.clamp(0.0, 2.0);
        if (mu > 0.01) {
          final vAlong = body.linearVelocity.dot(uSlope);
          final maxF = mu * gPerpMag;
          final fVec = vAlong > 0.05
              ? -uSlope * maxF
              : (vAlong < -0.05 ? uSlope * maxF : -uSlope * math.min(gParMag, maxF));
          if (fVec.length > 0.08) {
            reactions.add(
              ForceVectorSpec(symbol: 'f', force: fVec, kind: 'friction'),
            );
          }
        }
      }
    }

    // 2. Attached spring / spring_scale & constant external forces
    for (final j in _activeJoints) {
      if ((j.type == 'spring' || j.type == 'spring_scale') && j.bodyB == spec.id) {
        final anchorBody = _bodies[j.bodyA];
        if (anchorBody == null) continue;
        final pA = anchorBody.worldPoint(Vector2(j.anchorA[0], j.anchorA[1]));
        final pB = body.worldPoint(Vector2(j.anchorB[0], j.anchorB[1]));
        final delta = pB - pA;
        final dist = delta.length;
        if (dist > 1e-4) {
          final k = j.ratio > 0 ? j.ratio : 25.0;
          final restLen = (j.length != null && j.length! > 0.1) ? j.length! : 1.8;
          final elastic = (delta / dist) * (-k * (dist - restLen));
          if (elastic.length > 0.1) {
            reactions.add(
              ForceVectorSpec(
                symbol: j.type == 'spring_scale' ? 'F_拉' : 'F_弹',
                force: elastic,
                kind: 'tension',
              ),
            );
          }
        }
      } else if (j.type == 'force' && (j.bodyA == spec.id || j.bodyB == spec.id)) {
        final fExt = Vector2(j.anchorA[0], j.anchorA[1]);
        if (fExt.length > 0.05) {
          reactions.add(
            ForceVectorSpec(symbol: 'F_外', force: fExt, kind: 'friction'),
          );
        }
      }
    }

    // 3. Conveyor kinetic friction, liquid buoyancy, & electromagnetic field forces
    for (final envEntry in _specs.entries) {
      final envId = envEntry.key;
      final env = envEntry.value;
      if (envId.startsWith('conveyor') && g > 0.05) {
        final beltAngle = env.angleDeg * math.pi / 180.0;
        final uBelt = Vector2(math.cos(beltAngle), math.sin(beltAngle));
        final nBelt = Vector2(-math.sin(beltAngle), math.cos(beltAngle));
        final halfH = spec.shape == 'circle' ? spec.radius : spec.height / 2.0;
        final rel = body.position - Vector2(env.x, env.y);
        final onBelt = rel.dot(uBelt).abs() <= env.width / 2.0 + 0.1 &&
            ((rel.dot(nBelt) - halfH) - env.height / 2.0).abs() <= 0.16;
        if (onBelt) {
          final dv = env.vx - body.linearVelocity.dot(uBelt);
          if (dv.abs() > 0.08 && env.friction > 0.01) {
            final fMag = env.friction * m * g * math.cos(beltAngle).abs();
            reactions.add(
              ForceVectorSpec(
                symbol: 'f',
                force: uBelt * (dv >= 0 ? fMag : -fMag),
                kind: 'friction',
              ),
            );
          }
        }
      } else if (envId.startsWith('liquid') && g > 0.05 && !spec.id.startsWith('light')) {
        final halfH = spec.shape == 'circle' ? spec.radius : spec.height / 2.0;
        final waterTop = env.y + env.height / 2.0;
        final waterBot = env.y - env.height / 2.0;
        if ((body.position.x - env.x).abs() <= env.width / 2.0) {
          final overlapY = math.max(
            0.0,
            math.min(body.position.y + halfH, waterTop) -
                math.max(body.position.y - halfH, waterBot),
          );
          if (overlapY > 0.0) {
            final frac = (overlapY / math.max(0.05, 2.0 * halfH)).clamp(0.0, 1.0);
            final rho = env.angleDeg > 0.05 ? env.angleDeg : 4.0;
            final fBuoy = rho * _estimateArea(spec) * frac * g;
            if (fBuoy > 0.1) {
              reactions.add(
                ForceVectorSpec(
                  symbol: 'F_浮',
                  force: Vector2(0.0, fBuoy),
                  kind: 'normal',
                ),
              );
            }
          }
        }
      } else if (spec.id.startsWith('particle') &&
          (envId.startsWith('field_e') || envId.startsWith('field_b'))) {
        final inside = (body.position.x - env.x).abs() <= env.width / 2.0 &&
            (body.position.y - env.y).abs() <= env.height / 2.0;
        if (!inside) continue;
        final q = spec.angleDeg != 0.0 ? spec.angleDeg : 1.0;
        if (envId.startsWith('field_e')) {
          reactions.add(
            ForceVectorSpec(
              symbol: 'F_电',
              force: Vector2(q * env.vx, q * env.vy),
              kind: 'tension',
            ),
          );
        } else {
          final bz = env.angleDeg;
          final v = body.linearVelocity;
          final fLor = Vector2(q * v.y * bz, -q * v.x * bz);
          if (fLor.length > 0.05) {
            reactions.add(
              ForceVectorSpec(symbol: 'F_洛', force: fLor, kind: 'tension'),
            );
          }
        }
      }
    }

    final decomp = ForceDecomposition(
      axisA: axisA,
      axisB: axisB,
      axisALabel: axisALabel,
      axisBLabel: axisBLabel,
      angleRad: angleRad,
      reactionForces: reactions,
    );
    return decomp.isNotEmpty ? decomp : null;
  }

  /// Analytical parabola guide points for the projectile scenario.
  List<Vector2> computeTheoreticalParabola() {
    if (_scene.category != 'projectile') return const [];
    final g = _scene.world.gravity;
    if (g <= 0.05) return const [];

    if (_isBackendMotionProjectile) {
      final motion = _scene.motion!;
      final h = math.max(0.05, (motion['height_m'] as num?)?.toDouble() ?? 5.0);
      final v0 = math.max(0.05, (motion['speed_ms'] as num?)?.toDouble() ?? 6.0);
      final dirSign = (motion['direction'] as String? ?? 'right') == 'left'
          ? -1.0
          : 1.0;
      final totalT = math.sqrt(2.0 * h / g);
      if (totalT <= 0.01) return const [];
      const steps = 36;
      final pts = <Vector2>[];
      for (var i = 0; i <= steps; i++) {
        final t = totalT * (i / steps);
        final x = _motionProjectileStartX + dirSign * v0 * _motionScale * t;
        final y = _motionProjectileStartY - 0.5 * g * _motionScale * t * t;
        pts.add(Vector2(x, y));
      }
      return pts;
    }

    final proj = _firstOrNull(_scene.bodies.where((b) => b.bodyType == 'dynamic'));
    if (proj == null) return const [];
    final ground = _firstOrNull(_scene.bodies.where((b) => b.id == 'ground'));
    final groundTopY = ground != null ? (ground.y + ground.height / 2.0) : -2.02;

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

  /// Static equilibrium center-Y for a vertical spring oscillator.
  double? get springEquilibriumY {
    if (_scene.category != 'spring') return null;
    if (_isBackendMotionSpring) {
      return _motionSpringHorizontal ? null : 0.0;
    }
    final joint = _firstOrNull(_activeJoints.where((j) => j.type == 'spring'));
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

  /// Equilibrium center-X for a horizontal spring oscillator (e.g. backend motion SHM).
  double? get springEquilibriumX {
    if (_isBackendMotionSpring && _motionSpringHorizontal) {
      return 0.0;
    }
    return null;
  }

  List<JointSnapshot> getJointSnapshots() {
    final result = <JointSnapshot>[];
    for (final j in _activeJoints) {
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
        if (_isBackendMotionProjectile && g > 0.05) {
          final motion = _scene.motion!;
          final h = math.max(0.05, (motion['height_m'] as num?)?.toDouble() ?? 5.0);
          final v0 = math.max(0.05, (motion['speed_ms'] as num?)?.toDouble() ?? 6.0);
          final tFlight = math.sqrt(2.0 * h / g);
          final range = v0 * tFlight;
          final vImpact = math.sqrt(v0 * v0 + (g * tFlight) * (g * tFlight));
          return '理论射程 R = ${range.toStringAsFixed(2)} m · 飞行 ${tFlight.toStringAsFixed(2)} s · 落地速率 ${vImpact.toStringAsFixed(2)} m/s';
        }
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
        if (_isBackendMotionSpring) {
          final init = _computeBackendSpringInitialState(_scene.motion!, _scene.exam);
          final period = 2.0 * math.pi * math.sqrt(init.mass / init.stiffness);
          final vMax = init.amplitude * math.sqrt(init.stiffness / init.mass);
          final fMax = init.stiffness * init.amplitude;
          return '理论周期 T = ${period.toStringAsFixed(2)} s · 最大速率 ${vMax.toStringAsFixed(2)} m/s · 最大弹力 ${fMax.toStringAsFixed(1)} N';
        }
        final joint = _firstOrNull(_activeJoints.where((j) => j.type == 'spring'));
        final osc = _firstOrNull(_scene.bodies.where((b) => b.id == 'oscillator'));
        if (joint == null || osc == null || joint.ratio <= 0 || osc.mass <= 0) {
          return null;
        }
        final k = joint.ratio;
        final period = 2.0 * math.pi * math.sqrt(osc.mass / k);
        final eqStretch = g > 0 ? (osc.mass * g / k) : 0.0;
        return '理论周期 T = ${period.toStringAsFixed(2)} s · 平衡伸长 Δx = ${eqStretch.toStringAsFixed(2)} m';
      case 'composite':
        final conveyor = _firstOrNull(
          _scene.bodies.where((b) => b.id.startsWith('conveyor')),
        );
        if (conveyor != null && g > 0.05 && conveyor.friction > 0) {
          final a = conveyor.friction * g;
          final tCo = conveyor.vx.abs() / a;
          return '传送带 v_带=${conveyor.vx.toStringAsFixed(1)} m/s · 加速 a=${a.toStringAsFixed(2)} m/s² · 共速 t=${tCo.toStringAsFixed(2)} s';
        }
        final bField = _firstOrNull(
          _scene.bodies.where((b) => b.id.startsWith('field_b')),
        );
        final eField = _firstOrNull(
          _scene.bodies.where((b) => b.id.startsWith('field_e')),
        );
        final particle = _firstOrNull(
          _scene.bodies.where((b) => b.id.startsWith('particle')),
        );
        if (bField != null &&
            eField != null &&
            particle != null &&
            bField.angleDeg.abs() > 1e-4) {
          final vSel = eField.vy.abs() / bField.angleDeg.abs();
          return '速度选择器 · 平衡速度 v = E/B = ${vSel.toStringAsFixed(2)} m/s';
        }
        if (bField != null && particle != null && bField.angleDeg.abs() > 1e-4) {
          final q = (particle.angleDeg != 0 ? particle.angleDeg : 1.0).abs();
          final v0 = math.sqrt(particle.vx * particle.vx + particle.vy * particle.vy);
          final bAbs = bField.angleDeg.abs();
          final radius = particle.mass * v0 / (q * bAbs);
          final period = 2.0 * math.pi * particle.mass / (q * bAbs);
          return '洛伦兹圆周半径 R = ${radius.toStringAsFixed(2)} m · 周期 T = ${period.toStringAsFixed(2)} s';
        }
        if (eField != null && particle != null) {
          final q = particle.angleDeg != 0 ? particle.angleDeg : 1.0;
          final ay = (q * eField.vy / math.max(0.01, particle.mass)).abs();
          return '匀强偏转电场 · 竖直加速度 a_y = |qE|/m = ${ay.toStringAsFixed(2)} m/s²';
        }
        final liquid = _firstOrNull(
          _scene.bodies.where((b) => b.id.startsWith('liquid')),
        );
        if (liquid != null && g > 0.05) {
          final rho = liquid.angleDeg > 0.05 ? liquid.angleDeg : 4.0;
          return '阿基米德浮力实验 · 液体密度参数 ρ=${rho.toStringAsFixed(1)} · F_浮 = ρ·V_排·g';
        }
        final lens = _firstOrNull(
          _scene.bodies.where((b) => b.id.startsWith('lens')),
        );
        final light = _firstOrNull(
          _scene.bodies.where((b) => b.id.startsWith('light')),
        );
        if (lens != null && light != null) {
          final f = math.max(0.4, lens.radius);
          final lightBody = _bodies[light.id];
          final u = ((lens.x - (lightBody?.position.x ?? light.x))).abs();
          if ((u - f).abs() < 0.08) {
            return '凸透镜成像 (f=${f.toStringAsFixed(1)}m) · 物距 u≈f，折射光线平行不成像';
          }
          final v = (u * f) / (u - f);
          final kind = v > 0 ? '倒立实像' : '正立放大虚像';
          return '凸透镜成像 (f=${f.toStringAsFixed(1)}m) · 物距 u=${u.toStringAsFixed(2)}m · 像距 v=${v.abs().toStringAsFixed(2)}m ($kind)';
        }
        final mirror = _firstOrNull(
          _scene.bodies.where((b) => b.id.startsWith('mirror')),
        );
        if (mirror != null) {
          return '平面镜反射 · 入射角 θ_i = 反射角 θ_r（支持拖动光源实时观察光路）';
        }
        final arcBody = _firstOrNull(
          _scene.bodies.where((b) => b.id.startsWith('arc_track')),
        );
        if (arcBody != null && g > 0.05) {
          final vBot = math.sqrt(2.0 * g * arcBody.radius);
          return '1/4 圆弧光滑轨道 (R=${arcBody.radius.toStringAsFixed(1)}m) · 最低点理论速率 v = √(2gR) = ${vBot.toStringAsFixed(2)} m/s';
        }
        final rampBody = _firstOrNull(
          _scene.bodies.where((b) => b.id.contains('ramp')),
        );
        if (rampBody != null) {
          return '组合模型 · 斜面倾角 θ = ${rampBody.angleDeg.toStringAsFixed(0)}° · 构件数 ${_scene.bodies.length}';
        }
        return '原子构件组合仿真 · 构件数 ${_scene.bodies.length} · 约束数 ${_scene.joints.length}';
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
