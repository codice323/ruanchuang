import 'dart:math' as math;

import '../../../core/models/physics_scene.dart';

/// Relative placement instruction emitted by a VLM without raw (x, y) math.
class AssemblyPlacement {
  final String relation;
  final String? target;
  final String? slot;
  final double? ratio;
  final double? drop;
  final double? dx;
  final double? x;
  final double? y;
  final String? side;

  const AssemblyPlacement({
    required this.relation,
    this.target,
    this.slot,
    this.ratio,
    this.drop,
    this.dx,
    this.x,
    this.y,
    this.side,
  });

  factory AssemblyPlacement.fromJson(Map<String, dynamic> json) {
    return AssemblyPlacement(
      relation: json['relation'] as String? ?? 'on_ground',
      target: json['target'] as String?,
      slot: json['slot'] as String?,
      ratio: (json['ratio'] as num?)?.toDouble(),
      drop: (json['drop'] as num?)?.toDouble(),
      dx: (json['dx'] as num?)?.toDouble(),
      x: (json['x'] as num?)?.toDouble(),
      y: (json['y'] as num?)?.toDouble(),
      side: json['side'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'relation': relation,
        if (target != null) 'target': target,
        if (slot != null) 'slot': slot,
        if (ratio != null) 'ratio': ratio,
        if (drop != null) 'drop': drop,
        if (dx != null) 'dx': dx,
        if (x != null) 'x': x,
        if (y != null) 'y': y,
        if (side != null) 'side': side,
      };
}

class AssemblyPrimitive {
  final String id;
  final String type;
  final String label;
  final Map<String, dynamic> params;
  final AssemblyPlacement? place;
  final String? color;

  const AssemblyPrimitive({
    required this.id,
    required this.type,
    required this.label,
    this.params = const {},
    this.place,
    this.color,
  });

  double numParam(String key, double fallback) {
    final v = params[key];
    return v is num ? v.toDouble() : fallback;
  }

  String strParam(String key, String fallback) {
    final v = params[key];
    return v is String ? v : fallback;
  }

  factory AssemblyPrimitive.fromJson(Map<String, dynamic> json) {
    return AssemblyPrimitive(
      id: json['id'] as String? ?? 'p',
      type: json['type'] as String? ?? 'block',
      label: json['label'] as String? ?? json['id'] as String? ?? '物体',
      params: json['params'] is Map
          ? Map<String, dynamic>.from(json['params'] as Map)
          : const {},
      place: json['place'] is Map<String, dynamic>
          ? AssemblyPlacement.fromJson(json['place'] as Map<String, dynamic>)
          : null,
      color: json['color'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'label': label,
        if (params.isNotEmpty) 'params': params,
        if (place != null) 'place': place!.toJson(),
        if (color != null) 'color': color,
      };
}

class AssemblyConnector {
  final String id;
  final String type; // rope | spring | rod | const_force
  final String from;
  final String? to;
  final String? via;
  final Map<String, dynamic> params;

  const AssemblyConnector({
    required this.id,
    required this.type,
    required this.from,
    this.to,
    this.via,
    this.params = const {},
  });

  double numParam(String key, double fallback) {
    final v = params[key];
    return v is num ? v.toDouble() : fallback;
  }

  factory AssemblyConnector.fromJson(Map<String, dynamic> json) {
    return AssemblyConnector(
      id: json['id'] as String? ?? 'conn',
      type: json['type'] as String? ?? 'rope',
      from: json['from'] as String? ?? '',
      to: json['to'] as String?,
      via: json['via'] as String?,
      params: json['params'] is Map
          ? Map<String, dynamic>.from(json['params'] as Map)
          : const {},
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'from': from,
        if (to != null) 'to': to,
        if (via != null) 'via': via,
        if (params.isNotEmpty) 'params': params,
      };
}

class AssemblyGraph {
  final String sceneId;
  final String title;
  final String problemSummary;
  final List<String> tags;
  final WorldConfig world;
  final List<AssemblyPrimitive> primitives;
  final List<AssemblyConnector> connectors;
  final List<ParameterControl> controls;
  final List<String> keyFormulas;

  const AssemblyGraph({
    required this.sceneId,
    required this.title,
    required this.problemSummary,
    this.tags = const [],
    this.world = const WorldConfig(),
    this.primitives = const [],
    this.connectors = const [],
    this.controls = const [],
    this.keyFormulas = const [],
  });

  factory AssemblyGraph.fromJson(Map<String, dynamic> json) {
    return AssemblyGraph(
      sceneId: json['scene_id'] as String? ?? 'asm_scene_01',
      title: json['title'] as String? ?? '组合仿真实验',
      problemSummary: json['problem_summary'] as String? ?? '',
      tags: (json['tags'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      world: json['world'] is Map<String, dynamic>
          ? WorldConfig.fromJson(json['world'] as Map<String, dynamic>)
          : const WorldConfig(),
      primitives: (json['primitives'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AssemblyPrimitive.fromJson)
          .toList(),
      connectors: (json['connectors'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AssemblyConnector.fromJson)
          .toList(),
      controls: (json['controls'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ParameterControl.fromJson)
          .toList(),
      keyFormulas: (json['key_formulas'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'scene_id': sceneId,
        'title': title,
        'problem_summary': problemSummary,
        'tags': tags,
        'world': world.toJson(),
        'primitives': primitives.map((p) => p.toJson()).toList(),
        'connectors': connectors.map((c) => c.toJson()).toList(),
        'controls': controls.map((c) => c.toJson()).toList(),
        'key_formulas': keyFormulas,
      };
}

/// Deterministic geometric layout compiler: converts a coordinate-free
/// [AssemblyGraph] of atomic primitives into a zero-overlap [PhysicsSceneDSL].
class AtomicSceneCompiler {
  static const double _defaultGroundY = -2.2;

  static PhysicsSceneDSL compile(AssemblyGraph graph) {
    final bodies = <PhysicsBody>[];
    final bodyById = <String, PhysicsBody>{};
    final primById = <String, AssemblyPrimitive>{};
    final rampMeta = <String, _RampMeta>{};
    final joints = <PhysicsJoint>[];

    // Pass 1: Static terrain, supports, conveyor belts, and electromagnetic field regions
    for (final p in graph.primitives) {
      primById[p.id] = p;
      switch (p.type) {
        case 'ground':
          final len = p.numParam('length', 9.6).clamp(3.0, 10.2);
          final y = p.numParam('y', _defaultGroundY);
          const h = 0.4;
          final b = PhysicsBody(
            id: p.id,
            label: p.label,
            shape: 'box',
            bodyType: 'static',
            x: 0.0,
            y: y - h / 2.0,
            width: len,
            height: h,
            mass: 0.0,
            friction: p.numParam('friction', 0.25),
            restitution: 0.1,
            color: p.color ?? '#64748B',
          );
          bodies.add(b);
          bodyById[p.id] = b;
          break;

        case 'wall':
          final side = p.strParam('side', 'left');
          final h = p.numParam('height', 3.2).clamp(1.2, 5.5);
          final x = p.numParam('x', side == 'right' ? 4.2 : -4.2);
          final b = PhysicsBody(
            id: p.id,
            label: p.label,
            shape: 'box',
            bodyType: 'static',
            x: x,
            y: _defaultGroundY + h / 2.0,
            width: 0.36,
            height: h,
            mass: 0.0,
            friction: 0.1,
            restitution: 0.8,
            color: p.color ?? '#64748B',
          );
          bodies.add(b);
          bodyById[p.id] = b;
          break;

        case 'ceiling':
          final len = p.numParam('length', 5.0).clamp(1.5, 9.0);
          final y = p.numParam('y', 3.0);
          final b = PhysicsBody(
            id: p.id,
            label: p.label,
            shape: 'box',
            bodyType: 'static',
            x: 0.0,
            y: y,
            width: len,
            height: 0.26,
            mass: 0.0,
            color: p.color ?? '#64748B',
          );
          bodies.add(b);
          bodyById[p.id] = b;
          break;

        case 'ramp':
          final angleDeg = p.numParam('angle_deg', 30.0).clamp(8.0, 60.0);
          final theta = angleDeg * math.pi / 180.0;
          final rawW = p.numParam('base_width', 5.8).clamp(2.8, 7.6);
          const maxH = 4.2;
          final rawH = rawW * math.tan(theta);
          final effW = rawH <= maxH ? rawW : maxH / math.tan(theta);
          final effH = math.min(rawH, maxH);
          final baseX = p.numParam('x', 0.4);
          final baseY = p.numParam('y', -1.8);
          final id = p.id.contains('ramp') ? p.id : 'ramp_${p.id}';
          final b = PhysicsBody(
            id: id,
            label: p.label,
            shape: 'polygon',
            bodyType: 'static',
            x: baseX,
            y: baseY,
            width: effW,
            height: effH,
            angleDeg: angleDeg,
            mass: 0.0,
            friction: p.numParam('friction', 0.2),
            restitution: 0.1,
            color: p.color ?? '#64748B',
          );
          bodies.add(b);
          bodyById[p.id] = b;
          bodyById[id] = b;
          rampMeta[p.id] = _RampMeta(
            bodyId: id,
            topX: baseX - effW / 2.0,
            topY: baseY + effH,
            bottomX: baseX + effW / 2.0,
            bottomY: baseY,
            thetaRad: theta,
            angleDeg: angleDeg,
            slopeLength: effW / math.cos(theta),
          );
          break;

        case 'conveyor_belt':
          final len = p.numParam('length', 6.4).clamp(2.5, 8.8);
          final speed = p.numParam('speed_ms', 3.0);
          final mu = p.numParam('friction', 0.35).clamp(0.05, 1.5);
          final angleDeg = p.numParam('angle_deg', 0.0).clamp(-45.0, 45.0);
          final y = p.numParam('y', -1.1);
          const h = 0.56;
          final id = p.id.startsWith('conveyor') ? p.id : 'conveyor_${p.id}';
          final b = PhysicsBody(
            id: id,
            label: p.label,
            shape: 'box',
            bodyType: 'static',
            x: p.numParam('x', 0.0),
            y: y,
            width: len,
            height: h,
            angleDeg: angleDeg,
            mass: 0.0,
            friction: mu,
            restitution: 0.0,
            vx: speed,
            color: p.color ?? '#475569',
          );
          bodies.add(b);
          bodyById[p.id] = b;
          bodyById[id] = b;
          break;

        case 'fulcrum':
          final h = p.numParam('height', 0.8).clamp(0.4, 1.6);
          final id = p.id.contains('fulcrum') ? p.id : 'fulcrum_${p.id}';
          final b = PhysicsBody(
            id: id,
            label: p.label,
            shape: 'polygon',
            bodyType: 'static',
            x: p.numParam('x', 0.0),
            y: p.numParam('y', -0.8),
            width: 0.6,
            height: h,
            mass: 0.0,
            color: p.color ?? '#475569',
          );
          bodies.add(b);
          bodyById[p.id] = b;
          bodyById[id] = b;
          break;

        case 'liquid_tank':
          final w = p.numParam('width', 5.2).clamp(2.0, 8.6);
          final h = p.numParam('height', 3.0).clamp(1.2, 4.8);
          final id = p.id.startsWith('liquid') ? p.id : 'liquid_${p.id}';
          final b = PhysicsBody(
            id: id,
            label: p.label,
            shape: 'box',
            bodyType: 'kinematic',
            x: p.numParam('x', 0.0),
            y: p.numParam('y', -1.2),
            width: w,
            height: h,
            angleDeg: p.numParam('density', 4.0),
            friction: p.numParam('drag', 1.2),
            mass: 0.0,
            color: p.color ?? '#38BDF8',
          );
          bodies.add(b);
          bodyById[p.id] = b;
          bodyById[id] = b;
          break;

        case 'convex_lens':
          final id = p.id.startsWith('lens') ? p.id : 'lens_${p.id}';
          final b = PhysicsBody(
            id: id,
            label: p.label,
            shape: 'box',
            bodyType: 'static',
            x: p.numParam('x', 0.0),
            y: p.numParam('y', 0.0),
            width: 0.25,
            height: p.numParam('height', 3.4).clamp(1.6, 5.0),
            radius: p.numParam('focal_length', 1.5).clamp(0.5, 4.0),
            mass: 0.0,
            color: p.color ?? '#75E4D4',
          );
          bodies.add(b);
          bodyById[p.id] = b;
          bodyById[id] = b;
          break;

        case 'plane_mirror':
          final id = p.id.startsWith('mirror') ? p.id : 'mirror_${p.id}';
          final b = PhysicsBody(
            id: id,
            label: p.label,
            shape: 'box',
            bodyType: 'static',
            x: p.numParam('x', 0.0),
            y: p.numParam('y', -1.0),
            width: p.numParam('length', 4.6).clamp(1.2, 8.0),
            height: 0.16,
            angleDeg: p.numParam('angle_deg', 0.0),
            mass: 0.0,
            color: p.color ?? '#75E4D4',
          );
          bodies.add(b);
          bodyById[p.id] = b;
          bodyById[id] = b;
          break;

        case 'electric_field':
          final w = p.numParam('width', 5.2).clamp(1.5, 8.5);
          final h = p.numParam('height', 4.2).clamp(1.5, 6.0);
          final id = p.id.startsWith('field_e') ? p.id : 'field_e_${p.id}';
          final b = PhysicsBody(
            id: id,
            label: p.label,
            shape: 'box',
            bodyType: 'kinematic',
            x: p.numParam('x', 0.4),
            y: p.numParam('y', 0.0),
            width: w,
            height: h,
            mass: 0.0,
            vx: p.numParam('ex', 0.0),
            vy: p.numParam('ey', -4.0),
            color: p.color ?? '#F7CA77',
          );
          bodies.add(b);
          bodyById[p.id] = b;
          bodyById[id] = b;
          break;

        case 'magnetic_field':
          final w = p.numParam('width', 5.6).clamp(1.5, 8.5);
          final h = p.numParam('height', 4.6).clamp(1.5, 6.0);
          final id = p.id.startsWith('field_b') ? p.id : 'field_b_${p.id}';
          final b = PhysicsBody(
            id: id,
            label: p.label,
            shape: 'box',
            bodyType: 'kinematic',
            x: p.numParam('x', 0.8),
            y: p.numParam('y', 0.2),
            width: w,
            height: h,
            mass: 0.0,
            angleDeg: p.numParam('bz', -1.8),
            color: p.color ?? '#75E4D4',
          );
          bodies.add(b);
          bodyById[p.id] = b;
          bodyById[id] = b;
          break;

        case 'arc_track':
          final r = p.numParam('radius', 2.4).clamp(1.0, 3.6);
          final startDeg = p.numParam('start_deg', 180.0);
          final endDeg = p.numParam('end_deg', 270.0);
          final cx = p.numParam('x', -0.4);
          final cy = p.numParam('y', _defaultGroundY + r);
          final id = p.id.startsWith('arc_track') ? p.id : 'arc_track_${p.id}';
          final b = PhysicsBody(
            id: id,
            label: p.label,
            shape: 'polygon',
            bodyType: 'static',
            x: cx,
            y: cy,
            radius: r,
            width: startDeg,
            height: endDeg,
            mass: 0.0,
            friction: p.numParam('friction', 0.0),
            restitution: 0.05,
            color: p.color ?? '#64748B',
          );
          bodies.add(b);
          bodyById[p.id] = b;
          bodyById[id] = b;
          break;
      }
    }

    // Pass 2: Mounted attachments (pulley_wheel, beam on fulcrum)
    for (final p in graph.primitives) {
      if (p.type == 'beam') {
        final fulcrum = p.place?.target != null ? bodyById[p.place!.target!] : null;
        final bx = fulcrum?.x ?? p.numParam('x', 0.0);
        final by = fulcrum != null ? (fulcrum.y + fulcrum.height) : p.numParam('y', 0.0);
        final b = PhysicsBody(
          id: p.id,
          label: p.label,
          shape: 'box',
          bodyType: 'dynamic',
          x: bx,
          y: by,
          width: p.numParam('length', 6.0).clamp(2.5, 7.6),
          height: 0.2,
          mass: p.numParam('mass', 0.5),
          friction: 0.9,
          color: p.color ?? '#F59E0B',
        );
        bodies.add(b);
        bodyById[p.id] = b;
        if (fulcrum != null) {
          joints.add(
            PhysicsJoint(
              id: 'pivot_${p.id}',
              type: 'revolute',
              bodyA: fulcrum.id,
              bodyB: p.id,
              anchorA: [0.0, fulcrum.height],
              anchorB: const [0.0, 0.0],
            ),
          );
        }
        continue;
      }
      if (p.type != 'pulley_wheel') continue;
      final r = p.numParam('radius', 0.36).clamp(0.2, 0.65);
      double px = p.place?.x ?? 0.0;
      double py = p.place?.y ?? 2.8;

      final targetId = p.place?.target;
      if (targetId != null && rampMeta.containsKey(targetId)) {
        final rm = rampMeta[targetId]!;
        // Mount wheel cleanly tangent to the upper-left apex of the ramp
        px = rm.topX - r * 0.55;
        py = rm.topY + r * 0.72;
      } else if (targetId != null && bodyById.containsKey(targetId)) {
        final t = bodyById[targetId]!;
        px = t.x + (p.place?.dx ?? 0.0);
        py = t.y - t.height / 2.0 - r;
      }

      final id = p.id.contains('pulley') ? p.id : 'pulley_${p.id}';
      final b = PhysicsBody(
        id: id,
        label: p.label,
        shape: 'circle',
        bodyType: 'static',
        x: px,
        y: py,
        radius: r,
        mass: 0.0,
        color: p.color ?? '#94A3B8',
      );
      bodies.add(b);
      bodyById[p.id] = b;
      bodyById[id] = b;
    }

    // Pass 3: Movable dynamic bodies (block, ball, board_cart, movable_pulley, charged_particle, light_source)
    for (final p in graph.primitives) {
      if (p.type != 'block' &&
          p.type != 'ball' &&
          p.type != 'board_cart' &&
          p.type != 'movable_pulley' &&
          p.type != 'charged_particle' &&
          p.type != 'light_source') {
        continue;
      }

      if (p.type == 'light_source') {
        final id = p.id.startsWith('light') ? p.id : 'light_${p.id}';
        final b = PhysicsBody(
          id: id,
          label: p.label,
          shape: 'box',
          bodyType: 'dynamic',
          x: p.place?.x ?? p.numParam('x', -2.6),
          y: p.place?.y ?? p.numParam('y', 0.0),
          width: 0.36,
          height: p.numParam('height', 1.2).clamp(0.4, 2.4),
          mass: 0.5,
          vx: p.numParam('vx', 1.0),
          vy: p.numParam('vy', -0.8),
          color: p.color ?? '#F7CA77',
        );
        bodies.add(b);
        bodyById[p.id] = b;
        bodyById[id] = b;
        continue;
      }

      final isCircle = p.type == 'ball' ||
          p.type == 'charged_particle' ||
          p.type == 'movable_pulley';
      final w = p.type == 'board_cart'
          ? p.numParam('length', 3.2)
          : p.numParam('width', 0.85);
      final h = p.type == 'board_cart'
          ? p.numParam('height', 0.34)
          : p.numParam('height', 0.58);
      final r = p.type == 'charged_particle'
          ? p.numParam('radius', 0.22)
          : p.numParam('radius', p.type == 'movable_pulley' ? 0.38 : 0.4);
      final halfH = isCircle ? r : h / 2.0;

      double x = p.place?.x ?? 0.0;
      double y = p.place?.y ?? 0.5;
      double angleDeg = p.numParam('angle_deg', 0.0);
      double friction = p.numParam('friction', 0.2);

      final place = p.place;
      if (place != null) {
        switch (place.relation) {
          case 'on_slope':
            final rm = place.target != null ? rampMeta[place.target!] : null;
            if (rm != null) {
              final ratio = (place.ratio ?? 0.45).clamp(0.15, 0.82);
              final dist = rm.slopeLength * ratio;
              final contactX = rm.topX + dist * math.cos(rm.thetaRad);
              final contactY = rm.topY - dist * math.sin(rm.thetaRad);
              final normalOffset = halfH + 0.015;
              x = contactX + normalOffset * math.sin(rm.thetaRad);
              y = contactY + normalOffset * math.cos(rm.thetaRad);
              angleDeg = -rm.angleDeg;
              // Match ramp friction if block didn't specify a different one
              if (!p.params.containsKey('friction')) {
                friction = bodyById[rm.bodyId]?.friction ?? friction;
              }
            }
            break;

          case 'hang_below':
            final wheel = place.target != null ? bodyById[place.target!] : null;
            if (wheel != null) {
              final drop = (place.drop ?? 1.8).clamp(0.7, 3.6);
              final sideOffset = switch (place.side) {
                'left' => -wheel.radius,
                'right' => wheel.radius,
                _ => 0.0,
              };
              x = wheel.x + sideOffset;
              y = wheel.y - drop;
            }
            break;

          case 'on_conveyor':
            final belt = place.target != null ? bodyById[place.target!] : null;
            if (belt != null) {
              final ratio = (place.ratio ?? 0.18).clamp(0.08, 0.92);
              final beltAngleRad = belt.angleDeg * math.pi / 180.0;
              final localX = -belt.width / 2.0 + belt.width * ratio;
              final localY = belt.height / 2.0 + halfH + 0.015;
              x = belt.x + localX * math.cos(beltAngleRad) - localY * math.sin(beltAngleRad);
              y = belt.y + localX * math.sin(beltAngleRad) + localY * math.cos(beltAngleRad);
              angleDeg = belt.angleDeg;
              if (!p.params.containsKey('friction')) {
                friction = belt.friction;
              }
            }
            break;

          case 'on_beam':
            final beam = place.target != null ? bodyById[place.target!] : null;
            if (beam != null) {
              final arm = (place.dx ?? 1.5).clamp(
                -beam.width / 2.0 + 0.35,
                beam.width / 2.0 - 0.35,
              );
              x = beam.x + arm;
              y = beam.y + beam.height / 2.0 + halfH;
              joints.add(
                PhysicsJoint(
                  id: 'weld_${p.id}',
                  type: 'weld',
                  bodyA: beam.id,
                  bodyB: p.id,
                  anchorA: [arm, beam.height / 2.0],
                  anchorB: [0.0, -halfH],
                ),
              );
            }
            break;

          case 'in_liquid':
            final tank = place.target != null ? bodyById[place.target!] : null;
            if (tank != null) {
              x = tank.x + (place.dx ?? 0.0);
              y = tank.y + tank.height / 2.0 + (place.y ?? 0.25);
            }
            break;

          case 'on_top_of':
            final base = place.target != null ? bodyById[place.target!] : null;
            if (base != null) {
              x = base.x + (place.dx ?? 0.0);
              y = base.y + base.height / 2.0 + halfH + 0.01;
            }
            break;

          case 'on_ground':
            final ground = place.target != null
                ? bodyById[place.target!]
                : bodyById.values.cast<PhysicsBody?>().firstWhere(
                      (b) => b != null && b.bodyType == 'static' && b.shape == 'box',
                      orElse: () => null,
                    );
            final topY = ground != null
                ? ground.y + ground.height / 2.0
                : _defaultGroundY;
            x = place.x ?? 0.0;
            y = topY + halfH + 0.01;
            break;

          case 'in_region':
            final field = place.target != null ? bodyById[place.target!] : null;
            if (field != null) {
              final side = place.side ?? 'left';
              if (side == 'left') {
                x = field.x - field.width / 2.0 - r * 1.4;
                y = field.y + (place.y ?? 0.0);
              } else if (side == 'right') {
                x = field.x + field.width / 2.0 + r * 1.4;
                y = field.y + (place.y ?? 0.0);
              } else {
                x = field.x + (place.dx ?? 0.0);
                y = field.y + (place.y ?? 0.0);
              }
            }
            break;

          case 'on_arc':
            final arc = place.target != null ? bodyById[place.target!] : null;
            if (arc != null) {
              final ratio = (place.ratio ?? 0.08).clamp(0.03, 0.95);
              final deg = arc.width + (arc.height - arc.width) * ratio;
              final rad = deg * math.pi / 180.0;
              final innerR = math.max(0.2, arc.radius - halfH - 0.03);
              x = arc.x + math.cos(rad) * innerR;
              y = arc.y + math.sin(rad) * innerR;
            }
            break;
        }
      }

      final id = p.type == 'charged_particle' && !p.id.startsWith('particle')
          ? 'particle_${p.id}'
          : (p.type == 'movable_pulley' && !p.id.contains('pulley')
              ? 'pulley_${p.id}'
              : p.id);
      final charge = p.type == 'charged_particle'
          ? p.numParam('charge', 1.0)
          : angleDeg;

      final b = PhysicsBody(
        id: id,
        label: p.label,
        shape: isCircle ? 'circle' : 'box',
        bodyType: 'dynamic',
        x: x,
        y: y,
        width: w,
        height: h,
        radius: r,
        angleDeg: charge,
        mass: p.numParam('mass', 2.0),
        friction: friction,
        restitution: p.numParam('restitution', isCircle ? 0.8 : 0.1),
        vx: p.numParam('vx', 0.0),
        vy: p.numParam('vy', 0.0),
        color: p.color ??
            (p.type == 'charged_particle'
                ? (charge >= 0 ? '#F28B82' : '#75E4D4')
                : '#3B82F6'),
      );
      bodies.add(b);
      bodyById[p.id] = b;
      bodyById[id] = b;
    }

    // Pass 4: Connectors (rope, spring, rod, const_force)
    for (final c in graph.connectors) {
      final fromBody = bodyById[c.from];
      if (fromBody == null) continue;

      switch (c.type) {
        case 'rope':
          final toBody = c.to != null ? bodyById[c.to!] : null;
          if (toBody == null) continue;
          final wheel = c.via != null ? bodyById[c.via!] : null;
          if (wheel != null) {
            // Pulley rope routing from A -> wheel groove -> B
            final gaA = _pulleyTangentAnchor(wheel, fromBody);
            final gaB = _pulleyTangentAnchor(wheel, toBody);
            joints.add(
              PhysicsJoint(
                id: c.id,
                type: 'pulley',
                bodyA: fromBody.id,
                bodyB: toBody.id,
                anchorA: const [0.0, 0.0],
                anchorB: const [0.0, 0.0],
                groundAnchorA: gaA,
                groundAnchorB: gaB,
                ratio: c.numParam('ratio', 1.0),
              ),
            );
          } else {
            final dist = math.sqrt(
              math.pow(toBody.x - fromBody.x, 2) +
                  math.pow(toBody.y - fromBody.y, 2),
            );
            joints.add(
              PhysicsJoint(
                id: c.id,
                type: 'distance',
                bodyA: fromBody.id,
                bodyB: toBody.id,
                length: c.numParam('length', math.max(0.4, dist)),
              ),
            );
          }
          break;

        case 'spring':
        case 'spring_scale':
          final toBody = c.to != null ? bodyById[c.to!] : null;
          if (toBody == null) continue;
          // If attached to a ramp, anchor spring at the ramp's top apex!
          List<double> anchorA = const [0.0, 0.0];
          double axWorld = fromBody.x;
          double ayWorld = fromBody.y;
          if (rampMeta.containsKey(c.from)) {
            final rm = rampMeta[c.from]!;
            anchorA = [rm.topX - fromBody.x, rm.topY - fromBody.y];
            axWorld = rm.topX;
            ayWorld = rm.topY;
          } else if (fromBody.bodyType == 'static' && fromBody.shape == 'box') {
            // Wall or ceiling inner surface
            if (fromBody.height > fromBody.width) {
              final dx = toBody.x >= fromBody.x
                  ? fromBody.width / 2.0
                  : -fromBody.width / 2.0;
              anchorA = [dx, 0.0];
              axWorld = fromBody.x + dx;
            } else {
              anchorA = [0.0, -fromBody.height / 2.0];
              ayWorld = fromBody.y - fromBody.height / 2.0;
            }
          }
          final dist = math.sqrt(
            math.pow(toBody.x - axWorld, 2) + math.pow(toBody.y - ayWorld, 2),
          );
          final restLen = c.params.containsKey('rest_length')
              ? c.numParam('rest_length', dist)
              : math.max(0.6, dist * 0.78);
          joints.add(
            PhysicsJoint(
              id: c.id,
              type: c.type,
              bodyA: fromBody.id,
              bodyB: toBody.id,
              anchorA: anchorA,
              anchorB: const [0.0, 0.0],
              ratio: c.numParam('stiffness', c.type == 'spring_scale' ? 35.0 : 28.0),
              length: restLen,
            ),
          );
          break;

        case 'rod':
          final toBody = c.to != null ? bodyById[c.to!] : null;
          if (toBody == null) continue;
          final dist = math.sqrt(
            math.pow(toBody.x - fromBody.x, 2) +
                math.pow(toBody.y - fromBody.y, 2),
          );
          joints.add(
            PhysicsJoint(
              id: c.id,
              type: 'distance',
              bodyA: fromBody.id,
              bodyB: toBody.id,
              length: c.numParam('length', math.max(0.4, dist)),
            ),
          );
          break;

        case 'const_force':
          final mag = c.numParam('magnitude', 10.0);
          final rad = c.numParam('angle_deg', 0.0) * math.pi / 180.0;
          joints.add(
            PhysicsJoint(
              id: c.id,
              type: 'force',
              bodyA: fromBody.id,
              bodyB: fromBody.id,
              anchorA: [mag * math.cos(rad), mag * math.sin(rad)],
              ratio: mag > 0 ? mag : 1.0,
            ),
          );
          break;
      }
    }

    return PhysicsSceneDSL(
      sceneId: graph.sceneId,
      title: graph.title,
      category: 'composite',
      engine: 'mechanics_2d',
      problemSummary: graph.problemSummary,
      world: graph.world,
      bodies: bodies,
      joints: joints,
      controls: graph.controls,
      keyFormulas: graph.keyFormulas,
    );
  }

  static List<double> _pulleyTangentAnchor(PhysicsBody wheel, PhysicsBody target) {
    final dx = target.x - wheel.x;
    final dy = target.y - wheel.y;
    // Vertically hanging body leaves directly from left/right side of groove
    if (dx.abs() <= wheel.radius * 1.35 && dy < 0) {
      final side = dx >= 0 ? wheel.radius : -wheel.radius;
      return [wheel.x + side, wheel.y];
    }
    // Sloped body leaves cleanly from upper tangent of groove
    return [wheel.x, wheel.y + wheel.radius * 0.75];
  }
}

class _RampMeta {
  final String bodyId;
  final double topX;
  final double topY;
  final double bottomX;
  final double bottomY;
  final double thetaRad;
  final double angleDeg;
  final double slopeLength;

  const _RampMeta({
    required this.bodyId,
    required this.topX,
    required this.topY,
    required this.bottomX,
    required this.bottomY,
    required this.thetaRad,
    required this.angleDeg,
    required this.slopeLength,
  });
}

/// 12 verified coordinate-free [AssemblyGraph] exemplars covering high-frequency
/// middle/high-school composite models (mechanics + conveyor + arc + EM fields).
///
/// Serves both as compiled showcase scenes and as Few-Shot exemplars for backend RAG!
const List<AssemblyGraph> kAtomicAssemblyExemplars = [
  // 1. Ramp + Pulley connected blocks
  AssemblyGraph(
    sceneId: 'asm_ramp_pulley_01',
    title: '斜面 + 定滑轮连接体',
    problemSummary: '倾角 30° 粗糙斜面上放置 2kg 物块 A，经顶端定滑轮悬挂 3kg 物块 B。',
    tags: ['斜面', '定滑轮', '连接体', '轻绳', '牛顿第二定律'],
    primitives: [
      AssemblyPrimitive(
        id: 'ramp1',
        type: 'ramp',
        label: '30° 斜面',
        params: {'angle_deg': 30.0, 'base_width': 5.6, 'friction': 0.2},
      ),
      AssemblyPrimitive(
        id: 'p1',
        type: 'pulley_wheel',
        label: '定滑轮',
        params: {'radius': 0.36},
        place: AssemblyPlacement(relation: 'mount_on', target: 'ramp1', slot: 'top'),
      ),
      AssemblyPrimitive(
        id: 'block_a',
        type: 'block',
        label: '物块 A (2kg)',
        params: {'mass': 2.0, 'width': 0.85, 'height': 0.55, 'friction': 0.2},
        place: AssemblyPlacement(relation: 'on_slope', target: 'ramp1', ratio: 0.55),
        color: '#3B82F6',
      ),
      AssemblyPrimitive(
        id: 'block_b',
        type: 'block',
        label: '物块 B (3kg)',
        params: {'mass': 3.0, 'width': 0.72, 'height': 0.72},
        place: AssemblyPlacement(relation: 'hang_below', target: 'p1', drop: 1.8, side: 'left'),
        color: '#EF4444',
      ),
    ],
    connectors: [
      AssemblyConnector(id: 'rope_ab', type: 'rope', from: 'block_a', to: 'block_b', via: 'p1'),
    ],
    controls: [
      ParameterControl(id: 'ctrl_ma', label: '物块 A 质量', targetId: 'block_a', property: 'mass', minValue: 0.5, maxValue: 10.0, step: 0.5, currentValue: 2.0, unit: 'kg'),
      ParameterControl(id: 'ctrl_mb', label: '物块 B 质量', targetId: 'block_b', property: 'mass', minValue: 0.5, maxValue: 10.0, step: 0.5, currentValue: 3.0, unit: 'kg'),
    ],
    keyFormulas: ['T - m_A·g·sin(θ) - f = m_A·a', 'm_B·g - T = m_B·a'],
  ),

  // 2. Ramp + Spring oscillator along slope
  AssemblyGraph(
    sceneId: 'asm_ramp_spring_01',
    title: '斜面 + 轻弹簧振子',
    problemSummary: '倾角 30° 光滑斜面顶端固定轻质弹簧，下端连接 2kg 物块沿斜面做简谐振动。',
    tags: ['斜面', '弹簧', '简谐振动', '胡克定律'],
    primitives: [
      AssemblyPrimitive(
        id: 'ramp1',
        type: 'ramp',
        label: '30° 光滑斜面',
        params: {'angle_deg': 30.0, 'base_width': 5.8, 'friction': 0.0},
      ),
      AssemblyPrimitive(
        id: 'block_s',
        type: 'block',
        label: '滑块 (2kg)',
        params: {'mass': 2.0, 'width': 0.82, 'height': 0.54, 'friction': 0.0},
        place: AssemblyPlacement(relation: 'on_slope', target: 'ramp1', ratio: 0.62),
        color: '#3B82F6',
      ),
    ],
    connectors: [
      AssemblyConnector(
        id: 'spring_ramp',
        type: 'spring',
        from: 'ramp1',
        to: 'block_s',
        params: {'stiffness': 25.0, 'rest_length': 1.8},
      ),
    ],
    controls: [
      ParameterControl(id: 'ctrl_k_ramp', label: '劲度系数 k', targetId: 'spring_ramp', property: 'stiffness', minValue: 10.0, maxValue: 80.0, step: 5.0, currentValue: 25.0, unit: 'N/m'),
    ],
    keyFormulas: ['m·g·sin(θ) - k·Δx = m·a', 'T = 2π·√(m/k)'],
  ),

  // 3. Horizontal Conveyor Belt accelerating stationary cargo
  AssemblyGraph(
    sceneId: 'asm_conveyor_01',
    title: '水平传送带物块加速',
    problemSummary: '速度 4m/s 向右运行的水平传送带左端轻放一质量 2kg 物块（μ=0.3），观察匀加速至共速过程。',
    tags: ['传送带', '共速', '动摩擦', '划痕'],
    primitives: [
      AssemblyPrimitive(
        id: 'conveyor_main',
        type: 'conveyor_belt',
        label: '传送带 (v=4m/s)',
        params: {'length': 7.0, 'speed_ms': 4.0, 'friction': 0.3},
      ),
      AssemblyPrimitive(
        id: 'cargo',
        type: 'block',
        label: '货物 (2kg)',
        params: {'mass': 2.0, 'width': 0.75, 'height': 0.55, 'friction': 0.3, 'vx': 0.0},
        place: AssemblyPlacement(relation: 'on_conveyor', target: 'conveyor_main', ratio: 0.14),
        color: '#F59E0B',
      ),
    ],
    controls: [
      ParameterControl(id: 'ctrl_belt_v', label: '传送带速度', targetId: 'conveyor_main', property: 'belt_speed', minValue: 1.0, maxValue: 7.0, step: 0.5, currentValue: 4.0, unit: 'm/s'),
    ],
    keyFormulas: ['a = μ·g', 't_共 = v_带 / (μ·g)', 'Δx_划痕 = v_带² / (2μg)'],
  ),

  // 4. Conveyor Belt reverse entry: decelerate to zero then reverse-accelerate to belt speed
  AssemblyGraph(
    sceneId: 'asm_conveyor_reverse_01',
    title: '传送带逆向减速折返',
    problemSummary: '物块以 3m/s 向左冲上向右运行（v=2.5m/s）的传送带，先向右匀减速至零再反向加速共速。',
    tags: ['传送带', '逆向冲上', '折返', '相对滑动'],
    primitives: [
      AssemblyPrimitive(
        id: 'conveyor_rev',
        type: 'conveyor_belt',
        label: '传送带 (→ 2.5m/s)',
        params: {'length': 7.4, 'speed_ms': 2.5, 'friction': 0.35},
      ),
      AssemblyPrimitive(
        id: 'cargo_rev',
        type: 'block',
        label: '滑块 (← 3m/s)',
        params: {'mass': 2.0, 'width': 0.72, 'height': 0.52, 'friction': 0.35, 'vx': -3.0},
        place: AssemblyPlacement(relation: 'on_conveyor', target: 'conveyor_rev', ratio: 0.75),
        color: '#EF4444',
      ),
    ],
    keyFormulas: ['a = μ·g (向右)', 'v(t) = -v₀ + μgt'],
  ),

  // 5. Charged Particle circular deflection in uniform Magnetic Field
  AssemblyGraph(
    sceneId: 'asm_magnetic_field_01',
    title: '匀强磁场带电粒子偏转',
    problemSummary: '正电荷粒子以水平初速度射入垂直纸面向里的匀强磁场，受洛伦兹力做匀速圆周运动。',
    tags: ['匀强磁场', '洛伦兹力', '圆周偏转', '带电粒子'],
    world: WorldConfig(gravity: 0.0),
    primitives: [
      AssemblyPrimitive(
        id: 'field_b_main',
        type: 'magnetic_field',
        label: '匀强磁场 B (入屏 ×)',
        params: {'bz': -2.0, 'width': 6.0, 'height': 4.8, 'x': 0.6, 'y': 0.0},
      ),
      AssemblyPrimitive(
        id: 'particle_p',
        type: 'charged_particle',
        label: '正粒子 (+q)',
        params: {'mass': 1.0, 'charge': 1.0, 'vx': 3.2, 'vy': 0.0, 'radius': 0.22},
        place: AssemblyPlacement(relation: 'in_region', target: 'field_b_main', side: 'left', y: -0.6),
      ),
    ],
    controls: [
      ParameterControl(id: 'ctrl_bz', label: '磁感应强度 B', targetId: 'field_b_main', property: 'bz', minValue: -4.0, maxValue: 4.0, step: 0.5, currentValue: -2.0, unit: 'T'),
    ],
    keyFormulas: ['F_洛 = q·v·B', 'R = m·v / (q·B)', 'T = 2π·m / (q·B)'],
  ),

  // 6. Charged Particle parabolic deflection in uniform Electric Field
  AssemblyGraph(
    sceneId: 'asm_electric_field_01',
    title: '匀强偏转电场类平抛',
    problemSummary: '正电荷粒子垂直射入竖直向下的匀强电场，水平匀速、竖直匀加速走出类平抛轨迹。',
    tags: ['匀强电场', '偏转电场', '类平抛', '带电粒子'],
    world: WorldConfig(gravity: 0.0),
    primitives: [
      AssemblyPrimitive(
        id: 'field_e_main',
        type: 'electric_field',
        label: '匀强电场 E (向下)',
        params: {'ex': 0.0, 'ey': -3.5, 'width': 6.2, 'height': 4.4, 'x': 0.4, 'y': 0.0},
      ),
      AssemblyPrimitive(
        id: 'particle_e',
        type: 'charged_particle',
        label: '正粒子 (+q)',
        params: {'mass': 1.0, 'charge': 1.0, 'vx': 3.5, 'vy': 0.0, 'radius': 0.22},
        place: AssemblyPlacement(relation: 'in_region', target: 'field_e_main', side: 'left', y: 1.1),
      ),
    ],
    controls: [
      ParameterControl(id: 'ctrl_ey', label: '电场强度 Ey', targetId: 'field_e_main', property: 'ey', minValue: -8.0, maxValue: 8.0, step: 0.5, currentValue: -3.5, unit: 'N/C'),
    ],
    keyFormulas: ['a_y = q·E / m', 'y = ½·(qE/m)·(x/v₀)²'],
  ),

  // 7. Velocity Selector (Crossed E + B fields: qE == qvB straight-line pass!)
  AssemblyGraph(
    sceneId: 'asm_crossed_fields_01',
    title: '速度选择器（正交电磁复合场）',
    problemSummary: '正交匀强电场（Ey=-6 N/C）与匀强磁场（Bz=-2 T）叠加，当 v=E/B=3 m/s 时粒子受平衡力匀速直线穿过。',
    tags: ['复合场', '速度选择器', '电场', '磁场', '平衡'],
    world: WorldConfig(gravity: 0.0),
    primitives: [
      AssemblyPrimitive(
        id: 'field_b_sel',
        type: 'magnetic_field',
        label: '磁场 B=-2T (×)',
        params: {'bz': -2.0, 'width': 6.4, 'height': 4.4, 'x': 0.4, 'y': 0.0},
      ),
      AssemblyPrimitive(
        id: 'field_e_sel',
        type: 'electric_field',
        label: '电场 E=-6N/C (↓)',
        params: {'ex': 0.0, 'ey': -6.0, 'width': 6.4, 'height': 4.4, 'x': 0.4, 'y': 0.0},
      ),
      AssemblyPrimitive(
        id: 'particle_sel',
        type: 'charged_particle',
        label: '粒子 (v=3m/s)',
        params: {'mass': 1.0, 'charge': 1.0, 'vx': 3.0, 'vy': 0.0, 'radius': 0.22},
        place: AssemblyPlacement(relation: 'in_region', target: 'field_b_sel', side: 'left', y: 0.0),
      ),
    ],
    controls: [
      ParameterControl(id: 'ctrl_sel_v', label: '粒子入射速度', targetId: 'particle_sel', property: 'vx', minValue: 1.0, maxValue: 6.0, step: 0.5, currentValue: 3.0, unit: 'm/s'),
      ParameterControl(id: 'ctrl_sel_b', label: '磁感应强度 B', targetId: 'field_b_sel', property: 'bz', minValue: -4.0, maxValue: -0.5, step: 0.5, currentValue: -2.0, unit: 'T'),
    ],
    keyFormulas: ['q·E = q·v·B', 'v_选 = E / B'],
  ),

  // 8. Board + Block stacked model (classic 高考板块模型)
  AssemblyGraph(
    sceneId: 'asm_board_block_01',
    title: '板块叠放模型（木板+滑块）',
    problemSummary: '光滑水平面上放置质量 4kg 长木板，板上叠放 1kg 滑块，水平恒力拉动木板观察相对滑动。',
    tags: ['板块模型', '叠放', '长木板', '临界加速度', '摩擦力'],
    primitives: [
      AssemblyPrimitive(
        id: 'ground_board',
        type: 'ground',
        label: '光滑水平面',
        params: {'length': 9.6, 'friction': 0.0},
      ),
      AssemblyPrimitive(
        id: 'board',
        type: 'board_cart',
        label: '长木板 (4kg)',
        params: {'mass': 4.0, 'length': 3.4, 'height': 0.34, 'friction': 0.3},
        place: AssemblyPlacement(relation: 'on_ground', target: 'ground_board', x: -1.4),
        color: '#F59E0B',
      ),
      AssemblyPrimitive(
        id: 'top_block',
        type: 'block',
        label: '滑块 (1kg)',
        params: {'mass': 1.0, 'width': 0.72, 'height': 0.52, 'friction': 0.3},
        place: AssemblyPlacement(relation: 'on_top_of', target: 'board', dx: 0.2),
        color: '#3B82F6',
      ),
    ],
    connectors: [
      AssemblyConnector(
        id: 'pull_board',
        type: 'const_force',
        from: 'board',
        params: {'magnitude': 16.0, 'angle_deg': 0.0},
      ),
    ],
    controls: [
      ParameterControl(id: 'ctrl_pull_f', label: '水平拉力 F', targetId: 'pull_board', property: 'force_mag', minValue: 2.0, maxValue: 35.0, step: 1.0, currentValue: 16.0, unit: 'N'),
    ],
    keyFormulas: ['a_临 = μ·g', 'F_临 = (M + m)·μ·g'],
  ),

  // 9. Angled constant pulling force on rough horizontal ground
  AssemblyGraph(
    sceneId: 'asm_const_force_01',
    title: '斜向上恒力拉粗糙物块',
    problemSummary: '粗糙水平面 2kg 物块受与水平成 37° 斜向上 15N 恒定拉力，减小正压力并产生向右加速度。',
    tags: ['恒定外力', '斜向上拉力', '粗糙水平面', '牛顿第二定律'],
    primitives: [
      AssemblyPrimitive(
        id: 'ground_f',
        type: 'ground',
        label: '粗糙水平面 (μ=0.25)',
        params: {'length': 9.6, 'friction': 0.25},
      ),
      AssemblyPrimitive(
        id: 'block_f',
        type: 'block',
        label: '物块 (2kg)',
        params: {'mass': 2.0, 'width': 0.9, 'height': 0.6, 'friction': 0.25},
        place: AssemblyPlacement(relation: 'on_ground', target: 'ground_f', x: -2.4),
        color: '#3B82F6',
      ),
    ],
    connectors: [
      AssemblyConnector(
        id: 'ext_f',
        type: 'const_force',
        from: 'block_f',
        params: {'magnitude': 15.0, 'angle_deg': 37.0},
      ),
    ],
    controls: [
      ParameterControl(id: 'ctrl_ext_f', label: '恒定拉力 F', targetId: 'ext_f', property: 'force_mag', minValue: 2.0, maxValue: 30.0, step: 1.0, currentValue: 15.0, unit: 'N'),
    ],
    keyFormulas: ['N = m·g - F·sin(θ)', 'F·cos(θ) - μ·N = m·a'],
  ),

  // 10. Collision + Wall Spring buffer (momentum + elastic PE conversion)
  AssemblyGraph(
    sceneId: 'asm_collision_spring_01',
    title: '碰撞 + 墙壁弹簧缓冲',
    problemSummary: '光滑水平面 2kg 小球以 5m/s 撞击连有墙壁轻弹簧的 2kg 滑块，观察动能向弹性势能转化。',
    tags: ['碰撞', '弹簧缓冲', '动量守恒', '弹性势能'],
    primitives: [
      AssemblyPrimitive(
        id: 'ground_cs',
        type: 'ground',
        label: '光滑水平轨道',
        params: {'length': 9.6, 'friction': 0.0},
      ),
      AssemblyPrimitive(
        id: 'wall_right',
        type: 'wall',
        label: '右侧固定墙',
        params: {'side': 'right', 'x': 4.1, 'height': 2.8},
      ),
      AssemblyPrimitive(
        id: 'striker',
        type: 'ball',
        label: '入射球 (2kg)',
        params: {'mass': 2.0, 'radius': 0.42, 'restitution': 0.95, 'friction': 0.0, 'vx': 5.0},
        place: AssemblyPlacement(relation: 'on_ground', target: 'ground_cs', x: -3.0),
        color: '#3B82F6',
      ),
      AssemblyPrimitive(
        id: 'buffer_block',
        type: 'block',
        label: '缓冲块 (2kg)',
        params: {'mass': 2.0, 'width': 0.8, 'height': 0.8, 'restitution': 0.95, 'friction': 0.0},
        place: AssemblyPlacement(relation: 'on_ground', target: 'ground_cs', x: 1.0),
        color: '#EF4444',
      ),
    ],
    connectors: [
      AssemblyConnector(
        id: 'wall_spring',
        type: 'spring',
        from: 'wall_right',
        to: 'buffer_block',
        params: {'stiffness': 35.0, 'rest_length': 2.9},
      ),
    ],
    keyFormulas: ['E_k = ½mv²', 'E_p = ½kx²', 'm₁v₁ = m₁v₁\' + m₂v₂\''],
  ),

  // 11. Quarter Circular Arc Smooth Track (mechanical energy conservation + centripetal force)
  AssemblyGraph(
    sceneId: 'asm_arc_track_01',
    title: '1/4 圆弧光滑轨道下滑',
    problemSummary: '小球从半径 2.4m 的 1/4 光滑圆弧轨道顶端静止滑下，验证底端速率 v=√(2gR) 与向心力。',
    tags: ['圆弧轨道', '机械能守恒', '向心力', '光滑轨道'],
    primitives: [
      AssemblyPrimitive(
        id: 'ground_arc',
        type: 'ground',
        label: '光滑水平出口',
        params: {'length': 9.6, 'friction': 0.0},
      ),
      AssemblyPrimitive(
        id: 'arc_track_1',
        type: 'arc_track',
        label: '1/4 圆弧 (R=2.4m)',
        params: {'radius': 2.4, 'start_deg': 180.0, 'end_deg': 270.0, 'x': -0.6, 'friction': 0.0},
      ),
      AssemblyPrimitive(
        id: 'arc_ball',
        type: 'ball',
        label: '小球 (1kg)',
        params: {'mass': 1.0, 'radius': 0.28, 'friction': 0.0, 'restitution': 0.1},
        place: AssemblyPlacement(relation: 'on_arc', target: 'arc_track_1', ratio: 0.06),
        color: '#F59E0B',
      ),
    ],
    keyFormulas: ['m·g·R = ½·m·v²', 'N - m·g = m·v² / R'],
  ),

  // 12. Horizontal Two-Block Rope Train pulled by constant external force (overall + isolation method)
  AssemblyGraph(
    sceneId: 'asm_double_blocks_rope_01',
    title: '水平双物块轻绳牵引连接体',
    problemSummary: '光滑水平面 2kg 物块 A 与 3kg 物块 B 以轻绳相连，15N 水平恒力拉动 B，验证整体法与隔离法内力张力 T=6N。',
    tags: ['连接体', '整体法', '隔离法', '轻绳张力', '恒力'],
    primitives: [
      AssemblyPrimitive(
        id: 'ground_train',
        type: 'ground',
        label: '光滑水平面',
        params: {'length': 9.6, 'friction': 0.0},
      ),
      AssemblyPrimitive(
        id: 'train_a',
        type: 'block',
        label: '物块 A (2kg)',
        params: {'mass': 2.0, 'width': 0.85, 'height': 0.65, 'friction': 0.0},
        place: AssemblyPlacement(relation: 'on_ground', target: 'ground_train', x: -2.8),
        color: '#3B82F6',
      ),
      AssemblyPrimitive(
        id: 'train_b',
        type: 'block',
        label: '物块 B (3kg)',
        params: {'mass': 3.0, 'width': 0.95, 'height': 0.72, 'friction': 0.0},
        place: AssemblyPlacement(relation: 'on_ground', target: 'ground_train', x: -0.6),
        color: '#EF4444',
      ),
    ],
    connectors: [
      AssemblyConnector(id: 'train_rope', type: 'rope', from: 'train_a', to: 'train_b'),
      AssemblyConnector(
        id: 'train_pull',
        type: 'const_force',
        from: 'train_b',
        params: {'magnitude': 15.0, 'angle_deg': 0.0},
      ),
    ],
    controls: [
      ParameterControl(id: 'ctrl_train_f', label: '牵引力 F', targetId: 'train_pull', property: 'force_mag', minValue: 5.0, maxValue: 35.0, step: 1.0, currentValue: 15.0, unit: 'N'),
    ],
    keyFormulas: ['a = F / (m_A + m_B)', 'T = m_A · F / (m_A + m_B)'],
  ),
];

/// Compiles all 12 verified coordinate-free atomic exemplars into runnable [PhysicsSceneDSL]s.
List<PhysicsSceneDSL> buildAtomicDemoScenes() =>
    kAtomicAssemblyExemplars.map(AtomicSceneCompiler.compile).toList(growable: false);

/// Exports all 12 verified AssemblyGraph exemplars as JSON for backend Few-Shot RAG indexing.
List<Map<String, dynamic>> exportAssemblyExemplarsForRag() =>
    kAtomicAssemblyExemplars.map((g) => g.toJson()).toList(growable: false);
