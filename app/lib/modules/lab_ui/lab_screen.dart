import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/app_settings.dart';
import '../../core/models/physics_scene.dart';
import '../../core/services/api_service.dart';
import '../../core/theme/manim_theme.dart';
import '../simulation/simulation_port.dart';
import '../snap/snap_problem_sheet.dart';
import '../tutor/tutor_slot.dart';
import 'widgets/telemetry_chart.dart';

class LabScreen extends StatefulWidget {
  /// Optional scene to load on open (e.g. the result of the snap flow).
  final PhysicsSceneDSL? initialScene;

  const LabScreen({super.key, this.initialScene});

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

  Duration _lastTick = Duration.zero;
  Duration _lastTelemetryRefresh = Duration.zero;
  bool _showVectors = true;
  bool _showDecomposition = true;
  bool _showTrails = true;
  bool _backendOnline = false;
  bool _loadingExplain = false;
  int _activeFormulaIndex = 0;
  ExplainResponse? _mentorReply;
  String? _lastChangedParam;

  bool get _isCircuit => _activeScene.engine == 'circuit_js';

  int get _activeSceneNumber {
    final idx = _presets.indexWhere((s) => s.category == _activeScene.category);
    return idx >= 0 ? idx + 1 : 1;
  }

  @override
  void initState() {
    super.initState();
    _presets = buildDefaultPresetScenes();
    _activeScene = widget.initialScene ?? _presets.first;
    _mechanicsEngine = MechanicsEngine(_activeScene);
    _circuitEngine =
        CircuitEngine(_isCircuit ? _activeScene.circuitNetlist : null);

    _ticker = createTicker(_onTick)..start();
    unawaited(_syncWithBackend(silent: true));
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

  void _onTick(Duration elapsed) {
    final dt = _lastTick == Duration.zero
        ? (1.0 / 60.0)
        : (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;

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

  void _selectScene(PhysicsSceneDSL scene) {
    setState(() {
      _activeScene = scene;
      _mentorReply = null;
      _lastChangedParam = null;
      _activeFormulaIndex = 0;
      _sliderDragStart.clear();
      if (scene.engine == 'circuit_js') {
        _circuitEngine.loadNetlist(scene.circuitNetlist);
      } else {
        _mechanicsEngine.loadScene(scene, autoPlay: true);
      }
    });
    _notifyCanvasAndTelemetry();
  }

  void _resetSimulation() {
    setState(() {
      if (_isCircuit) {
        _circuitEngine.loadNetlist(_activeScene.circuitNetlist);
      } else {
        _mechanicsEngine.reset(autoPlay: true);
      }
    });
    _notifyCanvasAndTelemetry();
  }

  void _togglePlayPause() {
    setState(() {
      if (_isCircuit) {
        _circuitEngine.isRunning = !_circuitEngine.isRunning;
      } else {
        _mechanicsEngine.isRunning = !_mechanicsEngine.isRunning;
      }
    });
  }

  void _cycleTimeScale() {
    setState(() {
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

  Future<void> _openSnapSheet() async {
    final result = await showModalBottomSheet<PhysicsSceneDSL>(
      context: context,
      isScrollControlled: true,
      backgroundColor: ManimColors.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
      ),
      builder: (_) => SnapProblemSheet(
        apiService: _api,
        initialCategory: _activeScene.category,
      ),
    );
    if (result != null && mounted) {
      _selectScene(result);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已加载仿真场景：${result.title}')),
      );
    }
  }

  Future<void> _openServerSettings() async {
    final controller = TextEditingController(text: _api.baseUrl);
    final updated = await showDialog<String>(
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
    if (updated != null && updated.isNotEmpty) {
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
  Widget build(BuildContext context) {
    final currentScene = _isCircuit ? _activeScene : _mechanicsEngine.scene;
    final isPlaying =
        _isCircuit ? _circuitEngine.isRunning : _mechanicsEngine.isRunning;
    final sceneNo = _activeSceneNumber.toString().padLeft(2, '0');

    return Scaffold(
      backgroundColor: ManimColors.bg,
      appBar: AppBar(
        backgroundColor: ManimColors.bg,
        elevation: 0,
        titleSpacing: 14,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: ManimColors.line),
        ),
        title: Row(
          children: [
            const Text(
              'P',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: ManimColors.ink,
                letterSpacing: -0.8,
              ),
            ),
            const Icon(
              Icons.north_east,
              size: 14,
              color: ManimColors.gold,
            ),
            const Text(
              'S',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: ManimColors.ink,
                letterSpacing: -0.8,
              ),
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'PhysSnap 拍物成真',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: ManimColors.ink,
                    ),
                  ),
                  Text(
                    'PHYSICS STUDIO',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 8.5,
                      color: ManimColors.muted,
                      letterSpacing: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '查看 DSL JSON',
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.all(6),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            onPressed: _openDslInspector,
            icon: const Icon(Icons.data_object, size: 18, color: ManimColors.muted),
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
                // 1. Numbered Editorial Scene Switcher (01 ~ 06)
                SizedBox(
                  height: 46,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    scrollDirection: Axis.horizontal,
                    itemCount: _presets.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final s = _presets[index];
                      final selected = s.category == _activeScene.category;
                      final label = kCategoryLabels[s.category] ?? s.title;
                      final numStr = (index + 1).toString().padLeft(2, '0');
                      return InkWell(
                        onTap: () => _selectScene(s),
                        borderRadius: BorderRadius.circular(ManimTheme.radius),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: selected
                                ? ManimColors.activeSurface
                                : Colors.transparent,
                            border: Border.all(
                              color: selected
                                  ? ManimColors.activeBorder
                                  : ManimColors.line,
                            ),
                            borderRadius: BorderRadius.circular(ManimTheme.radius),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                numStr,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: selected
                                      ? ManimColors.teal
                                      : ManimColors.muted.withValues(alpha: 0.7),
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                label,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: selected ? ManimColors.ink : ManimColors.muted,
                                  fontWeight:
                                      selected ? FontWeight.w600 : FontWeight.normal,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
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
                            child: _isCircuit
                                ? CircuitCanvas(
                                    engine: _circuitEngine,
                                    repaint: _frameNotifier,
                                    onSwitchToggled: (switchId) {
                                      final desc = _circuitEngine.toggleSwitch(switchId);
                                      setState(() {});
                                      _notifyCanvasAndTelemetry();
                                      unawaited(_requestAiExplanation(desc));
                                    },
                                  )
                                : MechanicsCanvas(
                                    engine: _mechanicsEngine,
                                    repaint: _frameNotifier,
                                    showVectors: _showVectors,
                                    showDecomposition: _showDecomposition,
                                    showTrails: _showTrails,
                                    onInteractionChanged: _notifyCanvasAndTelemetry,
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
                                            label: isPlaying ? '暂停' : '运行',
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
                          // Bottom-right drag hint for mechanics
                          if (!_isCircuit)
                            const Positioned(
                              right: 12,
                              bottom: 7,
                              child: Text(
                                'DRAG OBJECTS · 手指拖拽交互',
                                style: TextStyle(
                                  fontSize: 8.5,
                                  letterSpacing: 1.0,
                                  color: ManimColors.muted,
                                ),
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
                        onApplyScene: _selectScene,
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
                setState(() {
                  _mechanicsEngine.applyControl(ctrl, v);
                });
                _notifyCanvasAndTelemetry();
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
              onChanged: (_) {
                final desc = _circuitEngine.toggleSwitch(sw.id);
                setState(() {});
                _notifyCanvasAndTelemetry();
                unawaited(_requestAiExplanation(desc));
              },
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
                setState(() => _circuitEngine.updateVoltage(src.id, v));
                _notifyCanvasAndTelemetry();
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
                setState(() => _circuitEngine.updateResistance(res.id, v));
                _notifyCanvasAndTelemetry();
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
