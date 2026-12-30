import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/physics_scene.dart';
import '../simulation/simulation_port.dart';

String newNotebookId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256),
  ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

typedef CircuitSettings = ({
  Map<String, double> voltages,
  Map<String, double> resistances,
  Map<String, bool> switches,
});

class ExperimentConfig {
  final PhysicsSceneDSL scene;
  final CircuitSettings? circuit;

  const ExperimentConfig(this.scene, {this.circuit});

  factory ExperimentConfig.capture(
    PhysicsSceneDSL scene,
    CircuitEngine engine,
  ) {
    if (scene.engine != 'circuit_js') return ExperimentConfig(scene);
    return ExperimentConfig(
      scene,
      circuit: (
        voltages: {
          for (final item in engine.voltageSources) item.id: item.value,
        },
        resistances: {for (final item in engine.resistors) item.id: item.value},
        switches: {for (final item in engine.switches) item.id: item.isClosed},
      ),
    );
  }

  /// Validate the complete component layout before applying any saved values.
  bool restoreCircuit(CircuitEngine engine) {
    engine.loadNetlist(scene.circuitNetlist);
    final settings = circuit;
    if (settings == null) return false;
    bool matches(Iterable<CircuitElement> elements, Iterable<String> ids) {
      final actual = elements.map((item) => item.id).toSet();
      return actual.length == ids.length && actual.containsAll(ids);
    }

    if (!matches(engine.voltageSources, settings.voltages.keys) ||
        !matches(engine.resistors, settings.resistances.keys) ||
        !matches(engine.switches, settings.switches.keys)) {
      return false;
    }
    for (final item in engine.voltageSources) {
      final voltage = settings.voltages[item.id]!;
      if (item.value != voltage) engine.updateVoltage(item.id, voltage);
    }
    for (final item in engine.resistors) {
      final resistance = settings.resistances[item.id]!;
      if (item.value != resistance) {
        engine.updateResistance(item.id, resistance);
      }
    }
    for (final item in engine.switches) {
      if (item.isClosed != settings.switches[item.id]) {
        engine.toggleSwitch(item.id);
      }
    }
    return true;
  }

  Map<String, ({String label, String value, Object key})> get parameters {
    final settings = circuit;
    if (settings == null) {
      return {
        for (final control in scene.controls)
          control.id: (
            label: control.label,
            value:
                '${_number(control.currentValue)}${control.unit.isEmpty ? '' : ' ${control.unit}'}',
            key: control.step > 0
                ? ((control.currentValue - control.minValue) / control.step)
                      .round()
                : control.currentValue.toStringAsFixed(6),
          ),
        if (scene.category == 'lever')
          for (final joint in scene.joints)
            if (joint.type == 'weld' &&
                joint.bodyA == 'beam' &&
                joint.anchorA.isNotEmpty)
              'lever-arm:${joint.bodyB}': (
                label: joint.anchorA.first < 0 ? '左力臂' : '右力臂',
                value: '${joint.anchorA.first.abs().toStringAsFixed(2)} m',
                key: (joint.anchorA.first * 100).round(),
              ),
      };
    }
    return {
      for (final item in settings.voltages.entries)
        'v:${item.key}': (
          label: '${item.key} 电压',
          value: '${_number(item.value)} V',
          key: (item.value * 2).round(),
        ),
      for (final item in settings.resistances.entries)
        'r:${item.key}': (
          label: '${item.key} 电阻',
          value: '${_number(item.value)} Ω',
          key: ((item.value - 10) / 10).round(),
        ),
      for (final item in settings.switches.entries)
        's:${item.key}': (
          label: '${item.key} 开关',
          value: item.value ? '闭合' : '断开',
          key: item.value,
        ),
    };
  }

  static String _number(double value) =>
      value.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), '');

  String get summary =>
      parameters.values.take(2).map((p) => p.value).join(' · ');

  List<({String label, String text})> differences(ExperimentConfig original) {
    final before = original.parameters;
    final after = parameters;
    return [
      for (final id in {...before.keys, ...after.keys})
        if (before[id]?.key != after[id]?.key)
          (
            label: (after[id] ?? before[id])!.label,
            text: '${before[id]?.value ?? '—'} → ${after[id]?.value ?? '—'}',
          ),
    ];
  }

  bool sameParameters(ExperimentConfig other) =>
      scene.engine == other.scene.engine && differences(other).isEmpty;

  factory ExperimentConfig.fromJson(Map<String, dynamic> json) {
    final sceneJson = json['scene'] as Map<String, dynamic>;
    final data = json['circuit'] as Map<String, dynamic>?;
    final scene = PhysicsSceneDSL.fromJson(sceneJson);
    if (scene.sceneId.isEmpty ||
        (scene.engine == 'circuit_js' && data == null)) {
      throw const FormatException('Invalid experiment configuration');
    }
    return ExperimentConfig(
      scene,
      circuit: data == null
          ? null
          : (
              voltages: (data['voltages'] as Map<String, dynamic>).map(
                (id, value) => MapEntry(id, (value as num).toDouble()),
              ),
              resistances: (data['resistances'] as Map<String, dynamic>).map(
                (id, value) => MapEntry(id, (value as num).toDouble()),
              ),
              switches: Map<String, bool>.from(data['switches'] as Map),
            ),
    );
  }

  Map<String, dynamic> toJson() => {
    'scene': scene.toJson(),
    if (circuit case final settings?)
      'circuit': {
        'voltages': settings.voltages,
        'resistances': settings.resistances,
        'switches': settings.switches,
      },
  };
}

class NotebookExperiment {
  final String id;
  final ExperimentConfig config;
  final String name;
  final String observation;
  final DateTime savedAt;

  NotebookExperiment({
    required this.config,
    required this.name,
    this.observation = '',
    String? id,
    DateTime? savedAt,
  }) : id = id ?? newNotebookId(),
       savedAt = savedAt ?? DateTime.now();

  NotebookExperiment edit(String name, String observation) =>
      NotebookExperiment(
        id: id,
        config: config,
        name: name,
        observation: observation,
        savedAt: savedAt,
      );

  factory NotebookExperiment.fromJson(Map<String, dynamic> json) =>
      NotebookExperiment(
        id: json['id'] as String,
        config: ExperimentConfig.fromJson(
          json['config'] as Map<String, dynamic>,
        ),
        name: json['name'] as String,
        observation: json['observation'] as String,
        savedAt: DateTime.parse(json['savedAt'] as String),
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'config': config.toJson(),
    'name': name,
    'observation': observation,
    'savedAt': savedAt.toIso8601String(),
  };
}

class NotebookQuestion {
  final String id;
  final String title;
  final String hint;
  final String note;
  final bool snapped;
  final bool hasImage;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<NotebookExperiment> experiments;

  NotebookQuestion({
    required this.title,
    required this.hint,
    required this.note,
    required this.snapped,
    required this.hasImage,
    required List<NotebookExperiment> experiments,
    String? id,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : experiments = List.unmodifiable(experiments),
       id = id ?? newNotebookId(),
       createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now() {
    if (experiments.isEmpty) {
      throw const FormatException('Missing original experiment');
    }
  }

  ExperimentConfig get original => experiments.first.config;
  String get category => original.scene.category;
  String get categoryLabel => kCategoryLabels[category] ?? category;
  String get source => snapped ? '拍题' : '预设';
  String get summary => original.scene.problemSummary;
  bool get offline => original.scene.validationNotes.any(
    (note) => note.contains('离线') && note.contains('模板'),
  );

  NotebookExperiment? matching(ExperimentConfig config) {
    for (final experiment in experiments) {
      if (experiment.config.sameParameters(config)) return experiment;
    }
    return null;
  }

  NotebookQuestion edit({
    String? title,
    String? note,
    List<NotebookExperiment>? experiments,
  }) => NotebookQuestion(
    id: id,
    title: title ?? this.title,
    hint: hint,
    note: note ?? this.note,
    snapped: snapped,
    hasImage: hasImage,
    createdAt: createdAt,
    experiments: experiments ?? this.experiments,
  );

  factory NotebookQuestion.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1) {
      throw const FormatException('Unsupported notebook version');
    }
    return NotebookQuestion(
      id: json['id'] as String,
      title: json['title'] as String,
      hint: json['hint'] as String,
      note: json['note'] as String,
      snapped: json['snapped'] as bool,
      hasImage: json['hasImage'] as bool,
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      experiments: (json['experiments'] as List)
          .map(
            (entry) =>
                NotebookExperiment.fromJson(entry as Map<String, dynamic>),
          )
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'id': id,
    'title': title,
    'hint': hint,
    'note': note,
    'snapped': snapped,
    'hasImage': hasImage,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'experiments': experiments.map((entry) => entry.toJson()).toList(),
  };
}

class NotebookStore {
  static final instance = NotebookStore._default();
  static const _questionPrefix = 'notebook.question.';
  static const _imagePrefix = 'notebook.image.';
  final SharedPreferencesAsync Function() _openPreferences;
  late final SharedPreferencesAsync _prefs = _openPreferences();

  NotebookStore(SharedPreferencesAsync preferences)
    : _openPreferences = (() => preferences);
  NotebookStore._default() : _openPreferences = SharedPreferencesAsync.new;

  Future<({List<NotebookQuestion> questions, int unreadable})> list() async {
    final keys = (await _prefs.getKeys()).where(
      (key) => key.startsWith(_questionPrefix),
    );
    final entries = await Future.wait(
      keys.map((key) async {
        try {
          return await read(key.substring(_questionPrefix.length));
        } on FormatException {
          return null;
        } on TypeError {
          return null;
        }
      }),
    );
    final questions = entries.whereType<NotebookQuestion>().toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return (
      questions: questions,
      unreadable: entries.length - questions.length,
    );
  }

  Future<NotebookQuestion?> read(String id) async {
    final raw = await _prefs.getString('$_questionPrefix$id');
    if (raw == null) return null;
    final question = NotebookQuestion.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
    if (question.id != id) {
      throw const FormatException('Mismatched question ID');
    }
    return question;
  }

  Future<Uint8List?> image(String id) async {
    try {
      final raw = await _prefs.getString('$_imagePrefix$id');
      return raw == null ? null : base64Decode(raw);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<void> save(NotebookQuestion question, {Uint8List? newImage}) async {
    final previous = await read(question.id);
    final key = '$_questionPrefix${question.id}';
    final encoded = jsonEncode(question.toJson());
    if (previous != null || !question.hasImage) {
      await _prefs.setString(key, encoded);
      return;
    }
    if (newImage == null) throw StateError('Missing source image');
    final imageKey = '$_imagePrefix${question.id}';
    await _prefs.setString(imageKey, base64Encode(newImage));
    try {
      await _prefs.setString(key, encoded);
    } catch (_) {
      await _prefs.remove(imageKey);
      rethrow;
    }
  }

  Future<void> delete(String id) async {
    final question = await read(id);
    if (question == null) return;
    await _prefs.remove('$_questionPrefix$id');
    try {
      await _prefs.remove('$_imagePrefix$id');
    } catch (_) {
      await _prefs.setString(
        '$_questionPrefix$id',
        jsonEncode(question.toJson()),
      );
      rethrow;
    }
  }
}

String notebookDate(DateTime date) {
  final local = date.toLocal();
  final now = DateTime.now();
  if (local.year == now.year &&
      local.month == now.month &&
      local.day == now.day) {
    return '今天';
  }
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
}
