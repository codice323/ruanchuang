import 'dart:convert';

class WorldConfig {
  final double gravity;
  final double timeScale;

  const WorldConfig({
    this.gravity = 9.8,
    this.timeScale = 1.0,
  });

  WorldConfig copyWith({
    double? gravity,
    double? timeScale,
  }) {
    return WorldConfig(
      gravity: gravity ?? this.gravity,
      timeScale: timeScale ?? this.timeScale,
    );
  }

  factory WorldConfig.fromJson(Map<String, dynamic> json) {
    return WorldConfig(
      gravity: (json['gravity'] as num?)?.toDouble() ?? 9.8,
      timeScale: (json['time_scale'] as num?)?.toDouble() ?? 1.0,
    );
  }

  Map<String, dynamic> toJson() => {
        'gravity': gravity,
        'time_scale': timeScale,
      };
}

class PhysicsBody {
  final String id;
  final String label;
  final String shape; // box | circle | polygon
  final String bodyType; // dynamic | static | kinematic
  final double x;
  final double y;
  final double width;
  final double height;
  final double radius;
  final double angleDeg;
  final double mass;
  final double friction;
  final double restitution;
  final double vx;
  final double vy;
  final String color;

  const PhysicsBody({
    required this.id,
    required this.label,
    this.shape = 'box',
    this.bodyType = 'dynamic',
    this.x = 0.0,
    this.y = 0.0,
    this.width = 1.0,
    this.height = 1.0,
    this.radius = 0.5,
    this.angleDeg = 0.0,
    this.mass = 1.0,
    this.friction = 0.2,
    this.restitution = 0.2,
    this.vx = 0.0,
    this.vy = 0.0,
    this.color = '#3B82F6',
  });

  PhysicsBody copyWith({
    String? id,
    String? label,
    String? shape,
    String? bodyType,
    double? x,
    double? y,
    double? width,
    double? height,
    double? radius,
    double? angleDeg,
    double? mass,
    double? friction,
    double? restitution,
    double? vx,
    double? vy,
    String? color,
  }) {
    return PhysicsBody(
      id: id ?? this.id,
      label: label ?? this.label,
      shape: shape ?? this.shape,
      bodyType: bodyType ?? this.bodyType,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      radius: radius ?? this.radius,
      angleDeg: angleDeg ?? this.angleDeg,
      mass: mass ?? this.mass,
      friction: friction ?? this.friction,
      restitution: restitution ?? this.restitution,
      vx: vx ?? this.vx,
      vy: vy ?? this.vy,
      color: color ?? this.color,
    );
  }

  factory PhysicsBody.fromJson(Map<String, dynamic> json) {
    return PhysicsBody(
      id: json['id'] as String? ?? 'body',
      label: json['label'] as String? ?? '物体',
      shape: json['shape'] as String? ?? 'box',
      bodyType: json['body_type'] as String? ?? 'dynamic',
      x: (json['x'] as num?)?.toDouble() ?? 0.0,
      y: (json['y'] as num?)?.toDouble() ?? 0.0,
      width: (json['width'] as num?)?.toDouble() ?? 1.0,
      height: (json['height'] as num?)?.toDouble() ?? 1.0,
      radius: (json['radius'] as num?)?.toDouble() ?? 0.5,
      angleDeg: (json['angle_deg'] as num?)?.toDouble() ?? 0.0,
      mass: (json['mass'] as num?)?.toDouble() ?? 1.0,
      friction: (json['friction'] as num?)?.toDouble() ?? 0.2,
      restitution: (json['restitution'] as num?)?.toDouble() ?? 0.2,
      vx: (json['vx'] as num?)?.toDouble() ?? 0.0,
      vy: (json['vy'] as num?)?.toDouble() ?? 0.0,
      color: json['color'] as String? ?? '#3B82F6',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'shape': shape,
        'body_type': bodyType,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'radius': radius,
        'angle_deg': angleDeg,
        'mass': mass,
        'friction': friction,
        'restitution': restitution,
        'vx': vx,
        'vy': vy,
        'color': color,
      };
}

class PhysicsJoint {
  final String id;
  final String type; // pulley | revolute | distance | weld
  final String bodyA;
  final String bodyB;
  final List<double> anchorA;
  final List<double> anchorB;
  final List<double>? groundAnchorA;
  final List<double>? groundAnchorB;
  final double ratio;
  final double? length;

  const PhysicsJoint({
    required this.id,
    required this.type,
    required this.bodyA,
    required this.bodyB,
    this.anchorA = const [0.0, 0.0],
    this.anchorB = const [0.0, 0.0],
    this.groundAnchorA,
    this.groundAnchorB,
    this.ratio = 1.0,
    this.length,
  });

  PhysicsJoint copyWith({
    double? ratio,
    double? length,
  }) {
    return PhysicsJoint(
      id: id,
      type: type,
      bodyA: bodyA,
      bodyB: bodyB,
      anchorA: anchorA,
      anchorB: anchorB,
      groundAnchorA: groundAnchorA,
      groundAnchorB: groundAnchorB,
      ratio: ratio ?? this.ratio,
      length: length ?? this.length,
    );
  }

  static List<double> _parsePair(dynamic raw, List<double> fallback) {
    if (raw is List && raw.length >= 2) {
      return [
        (raw[0] as num).toDouble(),
        (raw[1] as num).toDouble(),
      ];
    }
    return fallback;
  }

  factory PhysicsJoint.fromJson(Map<String, dynamic> json) {
    return PhysicsJoint(
      id: json['id'] as String? ?? 'joint',
      type: json['type'] as String? ?? 'distance',
      bodyA: json['body_a'] as String? ?? '',
      bodyB: json['body_b'] as String? ?? '',
      anchorA: _parsePair(json['anchor_a'], const [0.0, 0.0]),
      anchorB: _parsePair(json['anchor_b'], const [0.0, 0.0]),
      groundAnchorA: json['ground_anchor_a'] != null
          ? _parsePair(json['ground_anchor_a'], const [0.0, 0.0])
          : null,
      groundAnchorB: json['ground_anchor_b'] != null
          ? _parsePair(json['ground_anchor_b'], const [0.0, 0.0])
          : null,
      ratio: (json['ratio'] as num?)?.toDouble() ?? 1.0,
      length: (json['length'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'body_a': bodyA,
        'body_b': bodyB,
        'anchor_a': anchorA,
        'anchor_b': anchorB,
        if (groundAnchorA != null) 'ground_anchor_a': groundAnchorA,
        if (groundAnchorB != null) 'ground_anchor_b': groundAnchorB,
        'ratio': ratio,
        if (length != null) 'length': length,
      };
}

class ParameterControl {
  final String id;
  final String label;
  final String targetId;
  final String property; // mass | friction | restitution | angle_deg | gravity | vx | length
  final double minValue;
  final double maxValue;
  final double step;
  final double currentValue;
  final String unit;

  const ParameterControl({
    required this.id,
    required this.label,
    required this.targetId,
    required this.property,
    required this.minValue,
    required this.maxValue,
    this.step = 0.1,
    required this.currentValue,
    this.unit = '',
  });

  ParameterControl copyWith({
    double? currentValue,
  }) {
    return ParameterControl(
      id: id,
      label: label,
      targetId: targetId,
      property: property,
      minValue: minValue,
      maxValue: maxValue,
      step: step,
      currentValue: currentValue ?? this.currentValue,
      unit: unit,
    );
  }

  factory ParameterControl.fromJson(Map<String, dynamic> json) {
    return ParameterControl(
      id: json['id'] as String? ?? 'ctrl',
      label: json['label'] as String? ?? '参数',
      targetId: json['target_id'] as String? ?? '',
      property: json['property'] as String? ?? 'mass',
      minValue: (json['min_value'] as num?)?.toDouble() ?? 0.0,
      maxValue: (json['max_value'] as num?)?.toDouble() ?? 10.0,
      step: (json['step'] as num?)?.toDouble() ?? 0.1,
      currentValue: (json['current_value'] as num?)?.toDouble() ?? 1.0,
      unit: json['unit'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'target_id': targetId,
        'property': property,
        'min_value': minValue,
        'max_value': maxValue,
        'step': step,
        'current_value': currentValue,
        'unit': unit,
      };
}

class PhysicsSceneDSL {
  final String sceneId;
  final String title;
  final String category;
  final String engine; // mechanics_2d | circuit_js
  final String problemSummary;
  final WorldConfig world;
  final List<PhysicsBody> bodies;
  final List<PhysicsJoint> joints;
  final List<ParameterControl> controls;
  final String? circuitNetlist;
  final List<String> keyFormulas;
  final List<String> validationNotes;
  final Map<String, dynamic>? motion;
  final Map<String, dynamic>? exam;

  const PhysicsSceneDSL({
    required this.sceneId,
    required this.title,
    required this.category,
    this.engine = 'mechanics_2d',
    required this.problemSummary,
    this.world = const WorldConfig(),
    this.bodies = const [],
    this.joints = const [],
    this.controls = const [],
    this.circuitNetlist,
    this.keyFormulas = const [],
    this.validationNotes = const [],
    this.motion,
    this.exam,
  });

  PhysicsSceneDSL copyWith({
    String? sceneId,
    String? title,
    String? category,
    String? engine,
    String? problemSummary,
    WorldConfig? world,
    List<PhysicsBody>? bodies,
    List<PhysicsJoint>? joints,
    List<ParameterControl>? controls,
    String? circuitNetlist,
    List<String>? keyFormulas,
    List<String>? validationNotes,
    Map<String, dynamic>? motion,
    Map<String, dynamic>? exam,
  }) {
    return PhysicsSceneDSL(
      sceneId: sceneId ?? this.sceneId,
      title: title ?? this.title,
      category: category ?? this.category,
      engine: engine ?? this.engine,
      problemSummary: problemSummary ?? this.problemSummary,
      world: world ?? this.world,
      bodies: bodies ?? this.bodies,
      joints: joints ?? this.joints,
      controls: controls ?? this.controls,
      circuitNetlist: circuitNetlist ?? this.circuitNetlist,
      keyFormulas: keyFormulas ?? this.keyFormulas,
      validationNotes: validationNotes ?? this.validationNotes,
      motion: motion ?? this.motion,
      exam: exam ?? this.exam,
    );
  }

  factory PhysicsSceneDSL.fromJson(Map<String, dynamic> json) {
    return PhysicsSceneDSL(
      sceneId: json['scene_id'] as String? ?? 'scene_01',
      title: json['title'] as String? ?? '物理仿真实验',
      category: json['category'] as String? ?? 'inclined_plane',
      engine: json['engine'] as String? ?? 'mechanics_2d',
      problemSummary: json['problem_summary'] as String? ?? '',
      world: json['world'] is Map<String, dynamic>
          ? WorldConfig.fromJson(json['world'] as Map<String, dynamic>)
          : const WorldConfig(),
      bodies: (json['bodies'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(PhysicsBody.fromJson)
          .toList(),
      joints: (json['joints'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(PhysicsJoint.fromJson)
          .toList(),
      controls: (json['controls'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ParameterControl.fromJson)
          .toList(),
      circuitNetlist: json['circuit_netlist'] as String?,
      keyFormulas: (json['key_formulas'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      validationNotes: (json['validation_notes'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      motion: json['motion'] is Map
          ? Map<String, dynamic>.from(json['motion'] as Map)
          : null,
      exam: json['exam'] is Map
          ? Map<String, dynamic>.from(json['exam'] as Map)
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'scene_id': sceneId,
        'title': title,
        'category': category,
        'engine': engine,
        'problem_summary': problemSummary,
        'world': world.toJson(),
        'bodies': bodies.map((b) => b.toJson()).toList(),
        'joints': joints.map((j) => j.toJson()).toList(),
        'controls': controls.map((c) => c.toJson()).toList(),
        'circuit_netlist': circuitNetlist,
        'key_formulas': keyFormulas,
        'validation_notes': validationNotes,
        if (motion != null) 'motion': motion,
        if (exam != null) 'exam': exam,
      };

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());
}

class ExplainResponse {
  final String explanation;
  final String nextSuggestion;
  final bool fromBackend;

  const ExplainResponse({
    required this.explanation,
    required this.nextSuggestion,
    this.fromBackend = false,
  });

  factory ExplainResponse.fromJson(Map<String, dynamic> json) {
    return ExplainResponse(
      explanation: json['explanation'] as String? ?? '参数已更新，请观察运动变化。',
      nextSuggestion: json['next_suggestion'] as String? ?? '尝试调整其他参数进行对比实验。',
      fromBackend: true,
    );
  }
}
