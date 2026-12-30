import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/physics_scene.dart';
import '../../core/services/api_service.dart';
import '../../core/theme/manim_theme.dart';
import '../notebook/notebook_editor.dart';
import '../notebook/notebook_store.dart';
import '../simulation/simulation_port.dart';
import '../snap/snap_problem_sheet.dart';
import '../tutor/tutor_slot.dart';
import 'widgets/lab_viewport.dart';
import 'widgets/studio_navigation.dart';
import 'widgets/telemetry_chart.dart';

class LabScreen extends StatefulWidget {
  /// Optional scene to load on open (e.g. the result of the snap flow).
  final PhysicsSceneDSL? initialScene;

  final SnapProblemResult? source;
  final NotebookQuestion? question;
  final NotebookExperiment? experiment;

  const LabScreen({super.key, this.initialScene, this.source, this.question, this.experiment})
    : assert((question == null) == (experiment == null));

  @override
  State<LabScreen> createState() => _LabScreenState();
}

class _LabScreenState extends State<LabScreen> with SingleTickerProviderStateMixin {
  final PhysSnapApiService _api = PhysSnapApiService(baseUrl: AppSettings.backendUrl);
  late List<PhysicsSceneDSL> _presets;
  late PhysicsSceneDSL _activeScene;
  late MechanicsEngine _mechanicsEngine;
  late CircuitEngine _circuitEngine;
  late Ticker _ticker;

  // Decoupled 60fps canvas repaint notifier & throttled (~12Hz) telemetry notifier
  // to avoid rebuilding the entire Scaffold / Sliders tree every frame.
  final ValueNotifier<int> _frameNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> _telemetryNotifier = ValueNotifier<int>(0);
  final Map<String, double> _sliderDragStart = {};

  Duration? _lastTick;
  Duration _lastTelemetryRefresh = Duration.zero;
  bool _showVectors = true;
  bool _showDecomposition = true;
  bool _showTrails = true;
  bool _backendOnline = false;
  bool _loadingExplain = false;
  int _activeFormulaIndex = 0;
  ExplainResponse? _mentorReply;
  String? _lastChangedParam;

  final _notebook = NotebookStore.instance;
  NotebookQuestion? _question;
  SnapProblemResult? _source;
  late ExperimentConfig _original;
  ExperimentConfig? _replayConfig;
  bool _confirming = false;
  bool _allowPop = false;

  ExperimentConfig get _currentConfig => ExperimentConfig.capture(
    _isCircuit ? _activeScene : _mechanicsEngine.scene,
    _circuitEngine,
  );

  bool get _hasUnsavedExperiment =>
      _question != null && _question!.matching(_currentConfig) == null;

  var _viewportKey = GlobalKey<LabViewportState>();

  bool get _isCircuit => _activeScene.engine == 'circuit_js';

  int get _activeSceneNumber {
    final idx = _presets.indexWhere((s) => s.category == _activeScene.category);
    return idx >= 0 ? idx + 1 : 1;
  }

  @override
  void initState() {
    super.initState();
    _presets = buildDefaultPresetScenes();
    _question = widget.question;
    _source = widget.source;
    _replayConfig = widget.experiment?.config;
    _activeScene = _replayConfig?.scene ?? widget.initialScene ?? _presets.first;
    _mechanicsEngine = MechanicsEngine(_activeScene)..isRunning = false;
    _circuitEngine =
        CircuitEngine(_isCircuit ? _activeScene.circuitNetlist : null)
          ..isRunning = false;

    _ticker = createTicker(_onTick);
    final replay = _replayConfig;
    if (replay != null && _isCircuit && !replay.restoreCircuit(_circuitEngine)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _notebookMessage('元件与记录不匹配，无法完整复现实验');
      });
    }
    _original = _question?.original ?? _currentConfig;
    if (replay == null) unawaited(_syncWithBackend(silent: true));
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frameNotifier.dispose();
    _telemetryNotifier.dispose();
    super.dispose();
  }

  void _notifyCanvasAndTelemetry() {
    _frameNotifier.value++;
    _telemetryNotifier.value++;
  }

  void _onMechanicsInteraction() {
    _notifyCanvasAndTelemetry();
    if (_question != null &&
        _mechanicsEngine.scene.category == 'lever' &&
        !_mechanicsEngine.isSlidingLeverWeight) {
      // Refresh the unsaved-experiment exit guard after a lever drag ends.
      setState(() {});
    }
  }

  void _onTick(Duration elapsed) {
    final previousTick = _lastTick;
    _lastTick = elapsed;
    if (previousTick == null) return;
    final dt = (elapsed - previousTick).inMicroseconds / 1e6;

    if (_isCircuit) {
      _circuitEngine.step(dt);
    } else {
      _mechanicsEngine.step(dt);
    }

    if (!mounted) return;
    _frameNotifier.value++;
    if (_lastTelemetryRefresh == Duration.zero ||
        (elapsed - _lastTelemetryRefresh).inMilliseconds >= 80) {
      _lastTelemetryRefresh = elapsed;
      _telemetryNotifier.value++;
    }
  }

  Future<void> _syncWithBackend({bool silent = false}) async {
    final online = await _api.checkHealth();
    if (!mounted) return;
    setState(() => _backendOnline = online);

    if (online) {
      final fetched = await _api.fetchPresets();
      if (!mounted) return;
      setState(() {
        _presets = mergeWithLocalPresets(fetched);
      });
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已连接后端并同步 ${fetched.length} 个物理实验模板')),
        );
      }
    } else if (!silent) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('后端暂不可达，当前运行在端侧离线仿真模式')),
      );
    }
  }

  Future<void> _changeScene(PhysicsSceneDSL scene) async {
    if (await _confirmLeave() && mounted) _selectScene(scene);
  }

  void _selectScene(PhysicsSceneDSL scene, {SnapProblemResult? source}) {
    setState(() {
      _setPlaying(false);
      _activeScene = scene;
      _viewportKey = GlobalKey<LabViewportState>();
      _question = null;
      _source = source;
      _replayConfig = null;
      _mentorReply = null;
      _lastChangedParam = null;
      _activeFormulaIndex = 0;
      _sliderDragStart.clear();
      if (scene.engine == 'circuit_js') {
        _circuitEngine.loadNetlist(scene.circuitNetlist);
      } else {
        _mechanicsEngine.loadScene(scene, autoPlay: false);
      }
      _original = _currentConfig;
    });
    _notifyCanvasAndTelemetry();
  }

  void _resetSimulation() {
    setState(() {
      _setPlaying(false);
      final replay = _replayConfig;
      if (_isCircuit) {
        if (replay == null) {
          _circuitEngine.loadNetlist(_activeScene.circuitNetlist);
        } else if (!replay.restoreCircuit(_circuitEngine)) {
          _notebookMessage('元件与记录不匹配，无法完整复现实验');
        }
      } else if (replay != null) {
        _mechanicsEngine.loadScene(replay.scene, autoPlay: false);
      } else {
        _mechanicsEngine.reset(autoPlay: false);
      }
    });
    _notifyCanvasAndTelemetry();
  }

  void _setPlaying(bool playing) {
    if (_isCircuit) {
      _circuitEngine.isRunning = playing;
    } else {
      _mechanicsEngine.isRunning = playing;
      if (!playing) _mechanicsEngine.endDrag();
    }

    if (playing) {
      _lastTick = null;
      _lastTelemetryRefresh = Duration.zero;
      _ticker.start();
    } else {
      _ticker.stop();
    }
  }

  void _togglePlayPause() {
    setState(() => _setPlaying(!_ticker.isActive));
    _notifyCanvasAndTelemetry();
  }

  void _updateParameter(VoidCallback update) {
    setState(() {
      _setPlaying(false);
      update();
    });
    _notifyCanvasAndTelemetry();
  }

  void _toggleCircuitSwitch(String switchId) {
    late final String description;
    _updateParameter(() {
      description = _circuitEngine.toggleSwitch(switchId);
    });
    unawaited(_requestAiExplanation(description));
  }

  void _cycleTimeScale() {
    _updateParameter(() {
      if (_mechanicsEngine.timeScale >= 1.0) {
        _mechanicsEngine.timeScale = 0.5;
      } else if (_mechanicsEngine.timeScale >= 0.5) {
        _mechanicsEngine.timeScale = 0.25;
      } else {
        _mechanicsEngine.timeScale = 1.0;
      }
    });
  }

  void _toggleGhostBaseline() {
    if (_mechanicsEngine.hasGhostBaseline) {
      setState(() => _mechanicsEngine.clearGhostBaseline());
      _notifyCanvasAndTelemetry();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('已清除对照组轨迹'),
          duration: Duration(seconds: 2),
        ),
      );
    } else {
      final label = _mechanicsEngine.captureGhostBaseline();
      setState(() {});
      _notifyCanvasAndTelemetry();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已锁定对照组（$label），调节滑块即可同屏对比！'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _requestAiExplanation(String changedParam) async {
    setState(() {
      _loadingExplain = true;
      _lastChangedParam = changedParam;
    });

    final telemetry = _isCircuit
        ? _circuitEngine.buildTelemetry()
        : _mechanicsEngine.buildTelemetry();
    final sceneForExplain = _isCircuit ? _activeScene : _mechanicsEngine.scene;

    final reply = await _api.explainParameterChange(
      scene: sceneForExplain,
      changedParam: changedParam,
      telemetry: telemetry,
    );
    if (!mounted) return;
    setState(() {
      _mentorReply = reply;
      _loadingExplain = false;
    });
  }

  void _notebookMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _requestBack() async {
    if (!await _confirmLeave() || !mounted) return;
    setState(() => _allowPop = true);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) await Navigator.of(context).maybePop();
  }

  Future<bool> _confirmLeave() async {
    if (_confirming) return false;
    if (!_hasUnsavedExperiment) return true;
    _confirming = true;
    setState(() => _setPlaying(false));
    _notifyCanvasAndTelemetry();
    try {
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('保存本次参数修改？'),
          content: const Text('当前参数还没有保存到这道题。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(context, 'discard'), child: const Text('放弃修改')),
            FilledButton(onPressed: () => Navigator.pop(context, 'save'), child: const Text('保存为新实验')),
          ],
        ),
      );
      if (!mounted) return false;
      if (choice == 'discard') return true;
      if (choice == 'save') {
        return await _openNotebookBookmark(allowNewQuestion: false);
      }
      return false;
    } finally {
      _confirming = false;
    }
  }

  String _experimentName(List<({String label, String text})> differences) {
    if (differences.isEmpty) return '调整参数';
    final first = differences.first.label;
    return differences.length == 1 ? '调整$first' : '调整$first等 ${differences.length} 项';
  }

  Future<bool> _openNotebookBookmark({bool allowNewQuestion = true}) async {
    setState(() => _setPlaying(false));
    _notifyCanvasAndTelemetry();
    final config = _currentConfig;
    final question = _question;
    final original = question?.original ?? _original;
    final changes = config.differences(original);
    if (question == null) return _saveNewQuestion(config, original: original);

    var saveAsNew = false;
    final existing = question.matching(config);
    final updated = await showNotebookEditor(
      context,
      title: existing == null ? '追加实验' : '已保存此实验',
      name: existing?.name ?? _experimentName(changes),
      note: existing?.observation ?? '',
      nameLabel: '实验名称',
      noteLabel: '本次观察',
      submit: existing == null ? '保存实验' : '保存名称与观察',
      preview: [
        '${question.title} · ${question.categoryLabel}',
        if (changes.isEmpty) '与原始实验条件相同'
        else for (final change in changes) '${change.label}  ${change.text}',
      ],
      alternativeLabel: allowNewQuestion ? '另存为新题' : null,
      alternative: () {
        saveAsNew = true;
        Navigator.of(context).pop();
      },
      save: (name, note) async {
        final latest = await _notebook.read(question.id);
        if (latest == null) throw StateError('Question unavailable');
        final duplicate = latest.matching(config);
        if (existing == null && duplicate != null) return latest;
        final edited = existing?.edit(name, note) ??
            NotebookExperiment(config: config, name: name, observation: note);
        final entries = [
          for (final item in latest.experiments)
            item.id == edited.id ? edited : item,
          if (existing == null) edited,
        ];
        final result = latest.edit(experiments: entries);
        await _notebook.save(result);
        return result;
      },
    );
    if (!mounted) return false;
    if (saveAsNew) return _saveNewQuestion(config, original: config, copyFrom: question);
    return _associateQuestion(updated);
  }

  Future<bool> _saveNewQuestion(
    ExperimentConfig config, {
    required ExperimentConfig original,
    NotebookQuestion? copyFrom,
  }) async {
    final changes = config.differences(original);
    final snapped = copyFrom?.snapped ?? (_source != null);
    final hint = copyFrom?.hint ?? _source?.hint ?? '';
    final scene = original.scene;
    final category = kCategoryLabels[scene.category] ?? scene.category;
    final saved = await showNotebookEditor(
      context,
      title: copyFrom == null ? '加入错题实验本' : '另存为新题',
      name: (copyFrom?.title ?? scene.title).trim().isEmpty ? category : copyFrom?.title ?? scene.title,
      nameLabel: '题目名称',
      noteLabel: '错因笔记',
      submit: '保存题目与实验',
      preview: [
        '$category · ${snapped ? '拍题' : '预设'}',
        '原始实验  ${original.summary}',
        for (final change in changes) '${change.label}  ${change.text}',
        '将保存 ${changes.isEmpty ? 1 : 2} 次实验',
      ],
      save: (name, note) async {
        final image = copyFrom == null ? _source?.image : await _notebook.image(copyFrom.id);
        final entry = NotebookQuestion(
          title: name, hint: hint, note: note, snapped: snapped, hasImage: image != null,
          experiments: [
            NotebookExperiment(config: original, name: '原始实验'),
            if (changes.isNotEmpty) NotebookExperiment(config: config, name: _experimentName(changes)),
          ],
        );
        await _notebook.save(entry, newImage: image);
        return entry;
      },
    );
    return mounted && _associateQuestion(saved);
  }

  bool _associateQuestion(NotebookQuestion? saved) {
    if (saved == null) return false;
    setState(() {
      _question = saved;
      _original = saved.original;
    });
    _notebookMessage('已保存到错题实验本');
    return true;
  }

  Future<void> _openSnapSheet() async {
    if (!await _confirmLeave() || !mounted) return;
    final result = await showModalBottomSheet<SnapProblemResult>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: ManimColors.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
      ),
      builder: (_) => SnapProblemSheet(
        baseUrl: _api.baseUrl,
        initialCategory: _activeScene.category,
      ),
    );
    if (result != null && mounted) {
      _selectScene(result.scene, source: result);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已加载仿真场景：${result.scene.title}')),
      );
    }
  }

  Future<void> _openServerSettings() async {
    final controller = TextEditingController(text: _api.baseUrl);
    final inspect = Object();
    final updated = await showDialog<Object>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ManimColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ManimTheme.radius),
          side: const BorderSide(color: ManimColors.line),
        ),
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'CLOUD ENDPOINT',
              style: TextStyle(
                fontSize: 9.5,
                letterSpacing: 2.0,
                color: ManimColors.teal,
              ),
            ),
            SizedBox(height: 4),
            Text(
              'FastAPI 后端地址配置',
              style: TextStyle(fontFamily: 'serif', fontSize: 19, color: ManimColors.ink),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '• Android 模拟器连接本机 Mac：http://10.0.2.2:8000\n'
              '• Android 真机（同 Wi-Fi）：http://<Mac局域网IP>:8000',
              style: TextStyle(fontSize: 12, color: ManimColors.muted, height: 1.5),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              style: const TextStyle(color: ManimColors.ink, fontSize: 13),
              decoration: const InputDecoration(
                labelText: '后端 Base URL',
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(inspect),
              child: const Text('查看场景数据'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消', style: TextStyle(color: ManimColors.muted)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ManimColors.gold,
              foregroundColor: ManimColors.bg,
              side: BorderSide.none,
            ),
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('保存并检测'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted) return;
    if (identical(updated, inspect)) {
      _openDslInspector();
    } else if (updated is String && updated.isNotEmpty) {
      _api.baseUrl = updated;
      AppSettings.backendUrl = updated;
      await AppSettings.persist();
      await _syncWithBackend();
    }
  }

  void _openDslInspector() {
    final current = _isCircuit ? _activeScene : _mechanicsEngine.scene;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ManimColors.bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ManimTheme.radius),
          side: const BorderSide(color: ManimColors.line),
        ),
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'SCENE SPECIFICATION',
              style: TextStyle(
                fontSize: 9.5,
                letterSpacing: 2.0,
                color: ManimColors.teal,
              ),
            ),
            SizedBox(height: 4),
            Text(
              'PhysicsSceneDSL JSON',
              style: TextStyle(fontFamily: 'serif', fontSize: 18, color: ManimColors.ink),
            ),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          height: 360,
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: ManimColors.surface,
              border: Border.all(color: ManimColors.line),
              borderRadius: BorderRadius.circular(2),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                current.toPrettyJson(),
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  color: ManimColors.teal,
                  height: 1.45,
                ),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  List<TelemetryMetric> _buildMetrics() {
    if (_isCircuit) {
      final rText = _circuitEngine.equivalentResistanceOhm.isFinite
          ? '${_circuitEngine.equivalentResistanceOhm.toStringAsFixed(0)} Ω'
          : '∞ Ω';
      return [
        TelemetryMetric(
          label: '电压 U',
          value: '${_circuitEngine.totalVoltageV.toStringAsFixed(1)} V',
          color: ManimColors.gold,
        ),
        TelemetryMetric(
          label: '电流 I',
          value: '${(_circuitEngine.totalCurrentA * 1000).toStringAsFixed(1)} mA',
          color: ManimColors.teal,
        ),
        TelemetryMetric(
          label: '等效电阻 R',
          value: rText,
          color: ManimColors.violet,
        ),
        TelemetryMetric(
          label: '总功率 P',
          value: '${_circuitEngine.totalPowerW.toStringAsFixed(2)} W',
          color: ManimColors.ink,
        ),
      ];
    }

    final t = _mechanicsEngine.buildTelemetry();
    return [
      TelemetryMetric(
        label: '时间 t',
        value: '${t['time_s']} s',
        color: ManimColors.ink,
      ),
      TelemetryMetric(
        label: '速率 v',
        value: '${t['primary_speed_ms']} m/s',
        color: ManimColors.teal,
      ),
      TelemetryMetric(
        label: '加速度 a',
        value: '${t['primary_accel_ms2']} m/s²',
        color: ManimColors.violet,
      ),
      TelemetryMetric(
        label: '动能 Ek',
        value: '${t['kinetic_energy_j']} J',
        color: ManimColors.gold,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: _allowPop || !_hasUnsavedExperiment,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && _hasUnsavedExperiment) unawaited(_requestBack());
    },
    child: _buildLab(context),
  );

  Widget _buildLab(BuildContext context) {
    final currentScene = _isCircuit ? _activeScene : _mechanicsEngine.scene;
    final isPlaying = _ticker.isActive;
    final sceneNo = _activeSceneNumber.toString().padLeft(2, '0');

    return Scaffold(
      backgroundColor: ManimColors.bg,
      appBar: StudioAppBar(
        actions: [
          IconButton(
            tooltip: _question == null ? '加入错题实验本' : '已关联错题实验本',
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.all(6),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            onPressed: _openNotebookBookmark,
            icon: Icon(_question == null ? Icons.bookmark_border : Icons.bookmark, size: 19, color: ManimColors.violet),
          ),
          IconButton(
            tooltip: _backendOnline ? '后端已在线' : '配置后端地址（当前离线）',
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.all(6),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            onPressed: _openServerSettings,
            icon: Icon(
              _backendOnline ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
              size: 18,
              color: _backendOnline ? ManimColors.teal : ManimColors.gold,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12, left: 4),
            child: InkWell(
              onTap: _openSnapSheet,
              borderRadius: BorderRadius.circular(ManimTheme.radius),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: ManimColors.activeSurface,
                  border: Border.all(color: ManimColors.gold.withValues(alpha: 0.72)),
                  borderRadius: BorderRadius.circular(ManimTheme.radius),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.camera_alt_outlined, size: 13.5, color: ManimColors.gold),
                    SizedBox(width: 4),
                    Text(
                      '拍题',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: ManimColors.ink,
                      ),
                    ),
                    SizedBox(width: 2),
                    Icon(Icons.north_east, size: 11.5, color: ManimColors.gold),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final canvasHeight = (constraints.maxHeight * 0.41).clamp(176.0, 320.0);
            return Column(
              children: [
                StudioCategoryRail(
                  tabs: [
                    for (final (index, scene) in _presets.indexed)
                      StudioCategoryTab(
                        label: kCategoryLabels[scene.category] ?? scene.title,
                        number: index + 1,
                        selected: scene.category == _activeScene.category,
                        onTap: () => _changeScene(scene),
                      ),
                  ],
                ),

                // 2. Math-To-Manim Observatory Stage (Radial Spotlight + Hairline Chrome)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Container(
                    height: canvasHeight,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      border: Border.all(color: ManimColors.line),
                      borderRadius: BorderRadius.circular(ManimTheme.radius),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(ManimTheme.radius - 1),
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: LabViewport(
                              key: _viewportKey,
                              showDragHint: !_isCircuit && isPlaying,
                              onMultitouchStart: () {
                                if (!_isCircuit) {
                                  _mechanicsEngine.endDrag();
                                  _onMechanicsInteraction();
                                }
                              },
                              child: _isCircuit
                                  ? CircuitCanvas(
                                      engine: _circuitEngine,
                                      repaint: _frameNotifier,
                                      onSwitchToggled: (id) {
                                        final viewport = _viewportKey.currentState;
                                        if (viewport?.isNavigating ?? false) return;
                                        viewport?.markContentTap();
                                        _toggleCircuitSwitch(id);
                                      },
                                    )
                                  : AbsorbPointer(
                                      absorbing: !isPlaying,
                                      child: MechanicsCanvas(
                                        engine: _mechanicsEngine,
                                        repaint: _frameNotifier,
                                        showVectors: _showVectors,
                                        showDecomposition: _showDecomposition,
                                        showTrails: _showTrails,
                                        onInteractionChanged: _onMechanicsInteraction,
                                      ),
                                    ),
                            ),
                          ),
                          // Stage top chrome: ● LIVE indicator + inline minimal controls
                          Positioned(
                            left: 12,
                            right: 10,
                            top: 8,
                            child: Row(
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: isPlaying ? ManimColors.teal : ManimColors.gold,
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: (isPlaying
                                                ? ManimColors.teal
                                                : ManimColors.gold)
                                            .withValues(alpha: 0.8),
                                        blurRadius: 8,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 7),
                                Text(
                                  _isCircuit ? 'LIVE CIRCUIT' : 'LIVE PHYSICS',
                                  style: const TextStyle(
                                    fontSize: 9.5,
                                    letterSpacing: 1.6,
                                    fontWeight: FontWeight.w600,
                                    color: ManimColors.muted,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _StageChromeButton(
                                            label: isPlaying ? '暂停' : '开始',
                                            active: !isPlaying,
                                            onTap: _togglePlayPause,
                                          ),
                                          _StageChromeButton(
                                            label: '重置 ↺',
                                            onTap: _resetSimulation,
                                          ),
                                          if (!_isCircuit) ...[
                                            _StageChromeButton(
                                              label: '${_mechanicsEngine.timeScale}x',
                                              onTap: _cycleTimeScale,
                                            ),
                                            _StageChromeButton(
                                              label: '矢量',
                                              active: _showVectors,
                                              onTap: () => setState(
                                                () => _showVectors = !_showVectors,
                                              ),
                                            ),
                                            _StageChromeButton(
                                              label: '分解',
                                              active: _showDecomposition,
                                              onTap: () => setState(
                                                () => _showDecomposition = !_showDecomposition,
                                              ),
                                            ),
                                            _StageChromeButton(
                                              label: '轨迹',
                                              active: _showTrails,
                                              onTap: () => setState(
                                                () => _showTrails = !_showTrails,
                                              ),
                                            ),
                                            _StageChromeButton(
                                              label: _mechanicsEngine.hasGhostBaseline
                                                  ? '清对照'
                                                  : '锁对照',
                                              active: _mechanicsEngine.hasGhostBaseline,
                                              accentColor: ManimColors.gold,
                                              onTap: _toggleGhostBaseline,
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 10),

                // 3. Real-time Telemetry Strip (throttled ~12Hz via ValueListenableBuilder)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: ValueListenableBuilder<int>(
                    valueListenable: _telemetryNotifier,
                    builder: (_, _, _) => TelemetryStrip(
                      metrics: _buildMetrics(),
                      curvePoints: _isCircuit
                          ? _circuitEngine.currentHistory
                          : _mechanicsEngine.speedHistory,
                      ghostCurvePoints: _isCircuit
                          ? const []
                          : (_mechanicsEngine.ghostBaseline?.speedHistory ?? const []),
                      curveLabel: _isCircuit ? 'I-t (mA)' : 'v-t (m/s)',
                      curveColor: _isCircuit ? ManimColors.gold : ManimColors.teal,
                      physicalTime: _isCircuit ? _circuitEngine.elapsedTime : null,
                    ),
                  ),
                ),

                // 4. Editorial Scrollable Content (Scene Intro, Controls, Reasoning Steps, AI Mentor)
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 26),
                    children: [
                      // Section A: Editorial Scene Header + Theoretical Answer
                      Row(
                        children: [
                          Text(
                            'PHYSICS STUDY  $sceneNo / ${_isCircuit ? "MNA SOLVER" : "BOX2D 60FPS"}',
                            style: const TextStyle(
                              fontSize: 9.5,
                              letterSpacing: 2.0,
                              fontWeight: FontWeight.w600,
                              color: ManimColors.teal,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        currentScene.title,
                        style: const TextStyle(
                          fontFamily: 'serif',
                          fontSize: 21,
                          fontWeight: FontWeight.w500,
                          color: ManimColors.ink,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        currentScene.problemSummary,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: ManimColors.muted,
                          height: 1.55,
                        ),
                      ),

                      if (!_isCircuit && _mechanicsEngine.theoreticalHint != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                          decoration: const BoxDecoration(
                            color: ManimColors.surface,
                            border: Border(
                              left: BorderSide(color: ManimColors.gold, width: 2.5),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'ANALYTICAL REFERENCE · 解析理论值',
                                style: TextStyle(
                                  fontSize: 8.5,
                                  letterSpacing: 1.6,
                                  color: ManimColors.muted,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                _mechanicsEngine.theoreticalHint!,
                                style: const TextStyle(
                                  fontFamily: 'serif',
                                  fontSize: 14,
                                  color: ManimColors.gold,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      const SizedBox(height: 18),
                      const Divider(height: 1, color: ManimColors.line),
                      const SizedBox(height: 16),

                      // Section B: MAKE IT YOURS · Parameter Sliders
                      const Text(
                        'MAKE IT YOURS · 实验参数实时调节',
                        style: TextStyle(
                          fontSize: 9.5,
                          letterSpacing: 2.0,
                          fontWeight: FontWeight.w600,
                          color: ManimColors.teal,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (_isCircuit)
                        ..._buildCircuitControls()
                      else
                        ..._buildMechanicsControls(currentScene),

                      // Section C: FOLLOW THE REASONING · Numbered Formula Step Cards
                      if (currentScene.keyFormulas.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        const Divider(height: 1, color: ManimColors.line),
                        const SizedBox(height: 16),
                        const Text(
                          'FOLLOW THE REASONING · 核心物理方程',
                          style: TextStyle(
                            fontSize: 9.5,
                            letterSpacing: 2.0,
                            fontWeight: FontWeight.w600,
                            color: ManimColors.teal,
                          ),
                        ),
                        const SizedBox(height: 10),
                        ...currentScene.keyFormulas.asMap().entries.map((entry) {
                          final idx = entry.key;
                          final formula = entry.value;
                          final isActive = idx == _activeFormulaIndex;
                          final stepNo = (idx + 1).toString().padLeft(2, '0');
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: InkWell(
                              onTap: () => setState(() => _activeFormulaIndex = idx),
                              borderRadius: BorderRadius.circular(ManimTheme.radius),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: isActive
                                      ? ManimColors.activeSurface
                                      : Colors.transparent,
                                  border: Border.all(
                                    color: isActive
                                        ? ManimColors.activeBorder
                                        : ManimColors.line,
                                  ),
                                  borderRadius: BorderRadius.circular(ManimTheme.radius),
                                ),
                                child: Row(
                                  children: [
                                    Text(
                                      stepNo,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: ManimColors.teal,
                                        fontFeatures: [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Text(
                                        formula,
                                        style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 13.5,
                                          color: ManimColors.gold,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }),
                      ],

                      const SizedBox(height: 12),
                      const Divider(height: 1, color: ManimColors.line),
                      const SizedBox(height: 16),

                      // Section D: AI PHYSICS MENTOR
                      Row(
                        children: [
                          const Text(
                            'AI PHYSICS MENTOR · 实时原理解析',
                            style: TextStyle(
                              fontSize: 9.5,
                              letterSpacing: 2.0,
                              fontWeight: FontWeight.w600,
                              color: ManimColors.teal,
                            ),
                          ),
                          const Spacer(),
                          InkWell(
                            onTap: _loadingExplain
                                ? null
                                : () => _requestAiExplanation(
                                      _lastChangedParam ?? '分析当前物理状态',
                                    ),
                            child: Container(
                              padding: const EdgeInsets.only(bottom: 2),
                              decoration: const BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(color: ManimColors.gold, width: 1),
                                ),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '讲解当前现象',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: ManimColors.gold,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  SizedBox(width: 3),
                                  Icon(
                                    Icons.north_east,
                                    size: 12,
                                    color: ManimColors.gold,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: ManimColors.surface,
                          border: Border.all(color: ManimColors.line),
                          borderRadius: BorderRadius.circular(ManimTheme.radius),
                        ),
                        child: _loadingExplain
                            ? const Row(
                                children: [
                                  SizedBox(
                                    width: 15,
                                    height: 15,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 1.8,
                                      color: ManimColors.teal,
                                    ),
                                  ),
                                  SizedBox(width: 10),
                                  Text(
                                    'AI 导师正在结合端侧遥测与理论公式生成解析...',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: ManimColors.muted,
                                    ),
                                  ),
                                ],
                              )
                            : _mentorReply != null
                                ? Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _mentorReply!.explanation,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: ManimColors.ink,
                                          height: 1.6,
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      Container(
                                        width: double.infinity,
                                        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                                        decoration: const BoxDecoration(
                                          color: ManimColors.activeSurface,
                                          border: Border(
                                            left: BorderSide(
                                              color: ManimColors.teal,
                                              width: 2,
                                            ),
                                          ),
                                        ),
                                        child: Text(
                                          '探索建议 · ${_mentorReply!.nextSuggestion}',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: ManimColors.gold,
                                            height: 1.5,
                                          ),
                                        ),
                                      ),
                                    ],
                                  )
                                : const Text(
                                    '拖动上方参数滑块或点击电路开关，AI 物理导师将结合实时物理遥测数据与解析公式为你剖析背后的物理规律。',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: ManimColors.muted,
                                      height: 1.55,
                                    ),
                                  ),
                      ),
                      // Extension slot for Member 4's Tutor plugin (Knowledge Tree / Guided Acts)
                      TutorSlot(
                        scene: currentScene,
                        onApplyScene: _changeScene,
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _buildMechanicsControls(PhysicsSceneDSL scene) {
    if (scene.controls.isEmpty) {
      return const [
        Text(
          '当前场景暂无可调滑块，可直接拖拽画布中的物体进行互动。',
          style: TextStyle(fontSize: 12, color: ManimColors.muted),
        ),
      ];
    }

    return scene.controls.map((ctrl) {
      final divisions = ctrl.step > 0
          ? ((ctrl.maxValue - ctrl.minValue) / ctrl.step).round().clamp(1, 200)
          : null;
      final value = ctrl.currentValue.clamp(ctrl.minValue, ctrl.maxValue);

      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  ctrl.label,
                  style: const TextStyle(fontSize: 12.5, color: ManimColors.ink),
                ),
                const Spacer(),
                Text(
                  '${value.toStringAsFixed(ctrl.step < 1 ? 2 : 1)} ${ctrl.unit}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ManimColors.gold,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            Slider(
              value: value,
              min: ctrl.minValue,
              max: ctrl.maxValue,
              divisions: divisions,
              onChangeStart: (startVal) {
                _sliderDragStart[ctrl.id] = startVal;
              },
              onChanged: (v) {
                _updateParameter(() {
                  _mechanicsEngine.applyControl(ctrl, v);
                  // Rebuilding the world can turn on engine playback.
                  _mechanicsEngine.isRunning = false;
                });
              },
              onChangeEnd: (v) {
                final startVal = _sliderDragStart.remove(ctrl.id) ?? value;
                if ((v - startVal).abs() < 1e-6) return;
                final desc = _mechanicsEngine.formatControlChange(ctrl, startVal, v);
                unawaited(_requestAiExplanation(desc));
              },
            ),
          ],
        ),
      );
    }).toList();
  }

  List<Widget> _buildCircuitControls() {
    final widgets = <Widget>[];

    for (final sw in _circuitEngine.switches) {
      widgets.add(
        Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          decoration: BoxDecoration(
            color: sw.isClosed ? ManimColors.activeSurface : ManimColors.surface,
            border: Border.all(
              color: sw.isClosed ? ManimColors.activeBorder : ManimColors.line,
            ),
            borderRadius: BorderRadius.circular(ManimTheme.radius),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              activeThumbColor: ManimColors.teal,
              title: Text(
                '开关 ${sw.id}（${sw.isClosed ? "闭合通路" : "断开断路"}）',
                style: const TextStyle(fontSize: 12.5, color: ManimColors.ink),
              ),
              value: sw.isClosed,
              onChanged: (_) => _toggleCircuitSwitch(sw.id),
            ),
          ),
        ),
      );
    }

    for (final src in _circuitEngine.voltageSources) {
      final val = src.value.clamp(1.0, 24.0);
      widgets.add(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '电源 ${src.id} 电压',
                  style: const TextStyle(fontSize: 12.5, color: ManimColors.ink),
                ),
                const Spacer(),
                Text(
                  '${val.toStringAsFixed(1)} V',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ManimColors.gold,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            Slider(
              value: val,
              min: 1.0,
              max: 24.0,
              divisions: 46,
              onChangeStart: (startVal) {
                _sliderDragStart['v_${src.id}'] = startVal;
              },
              onChanged: (v) {
                _updateParameter(() => _circuitEngine.updateVoltage(src.id, v));
              },
              onChangeEnd: (v) {
                final startVal = _sliderDragStart.remove('v_${src.id}') ?? val;
                if ((v - startVal).abs() < 1e-6) return;
                final desc = _circuitEngine.formatVoltageChange(src.id, startVal, v);
                unawaited(_requestAiExplanation(desc));
              },
            ),
          ],
        ),
      );
    }

    for (final res in _circuitEngine.resistors) {
      final val = res.value.clamp(10.0, 500.0);
      widgets.add(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '电阻 ${res.id} 阻值',
                  style: const TextStyle(fontSize: 12.5, color: ManimColors.ink),
                ),
                const Spacer(),
                Text(
                  '${val.toStringAsFixed(0)} Ω  · 分压 ${res.voltageDropV.abs().toStringAsFixed(1)}V',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: ManimColors.gold,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            Slider(
              value: val,
              min: 10.0,
              max: 500.0,
              divisions: 49,
              onChangeStart: (startVal) {
                _sliderDragStart['r_${res.id}'] = startVal;
              },
              onChanged: (v) {
                _updateParameter(() => _circuitEngine.updateResistance(res.id, v));
              },
              onChangeEnd: (v) {
                final startVal = _sliderDragStart.remove('r_${res.id}') ?? val;
                if ((v - startVal).abs() < 1e-6) return;
                final desc = _circuitEngine.formatResistanceChange(res.id, startVal, v);
                unawaited(_requestAiExplanation(desc));
              },
            ),
          ],
        ),
      );
    }

    return widgets;
  }
}

class _StageChromeButton extends StatelessWidget {
  final String label;
  final bool active;
  final Color accentColor;
  final VoidCallback onTap;

  const _StageChromeButton({
    required this.label,
    this.active = false,
    this.accentColor = ManimColors.teal,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(2),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
            color: active ? accentColor : ManimColors.muted,
            letterSpacing: 0.3,
          ),
        ),
      ),
    );
  }
}
