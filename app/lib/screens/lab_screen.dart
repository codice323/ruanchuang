import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

import '../data/preset_scenes.dart';
import '../engine/circuit_engine.dart';
import '../engine/mechanics_engine.dart';
import '../models/physics_scene.dart';
import '../services/api_service.dart';
import '../widgets/circuit_canvas.dart';
import '../widgets/mechanics_canvas.dart';
import '../widgets/snap_problem_sheet.dart';
import '../widgets/telemetry_chart.dart';

class LabScreen extends StatefulWidget {
  const LabScreen({super.key});

  @override
  State<LabScreen> createState() => _LabScreenState();
}

class _LabScreenState extends State<LabScreen> with SingleTickerProviderStateMixin {
  final PhysSnapApiService _api = PhysSnapApiService();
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
  bool _showTrails = true;
  bool _backendOnline = false;
  bool _loadingExplain = false;
  ExplainResponse? _mentorReply;
  String? _lastChangedParam;

  bool get _isCircuit => _activeScene.engine == 'circuit_js';

  @override
  void initState() {
    super.initState();
    _presets = buildDefaultPresetScenes();
    _activeScene = _presets.first;
    _mechanicsEngine = MechanicsEngine(_activeScene);
    _circuitEngine = CircuitEngine(null);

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
    // Repaint canvas only (60fps, zero full-tree rebuild)
    _frameNotifier.value++;
    // Throttle telemetry numbers & sparkline updates to ~12Hz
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
        _presets = fetched;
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
      backgroundColor: const Color(0xFF111827),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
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
        backgroundColor: const Color(0xFF111827),
        title: const Text('FastAPI 后端地址配置'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '• Android 模拟器连接本机 Mac：http://10.0.2.2:8000\n'
              '• Android 真机（同 Wi-Fi）：http://<Mac局域网IP>:8000',
              style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              decoration: const InputDecoration(
                labelText: '后端 Base URL',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('保存并检测'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (updated != null && updated.isNotEmpty) {
      _api.baseUrl = updated;
      await _syncWithBackend();
    }
  }

  void _openDslInspector() {
    final current = _isCircuit ? _activeScene : _mechanicsEngine.scene;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A),
        title: const Text('PhysicsSceneDSL JSON'),
        content: SizedBox(
          width: double.maxFinite,
          height: 360,
          child: SingleChildScrollView(
            child: SelectableText(
              current.toPrettyJson(),
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 11.5,
                color: Color(0xFF93C5FD),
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
          label: '电源电压 U',
          value: '${_circuitEngine.totalVoltageV.toStringAsFixed(1)} V',
          color: const Color(0xFFFCA5A5),
        ),
        TelemetryMetric(
          label: '回路电流 I',
          value: '${(_circuitEngine.totalCurrentA * 1000).toStringAsFixed(1)} mA',
          color: const Color(0xFFFACC15),
        ),
        TelemetryMetric(
          label: '等效电阻 R',
          value: rText,
          color: const Color(0xFF38BDF8),
        ),
        TelemetryMetric(
          label: '总功率 P',
          value: '${_circuitEngine.totalPowerW.toStringAsFixed(2)} W',
          color: const Color(0xFF34D399),
        ),
      ];
    }

    final t = _mechanicsEngine.buildTelemetry();
    return [
      TelemetryMetric(
        label: '时间 t',
        value: '${t['time_s']} s',
        color: const Color(0xFFE2E8F0),
      ),
      TelemetryMetric(
        label: '速率 v',
        value: '${t['primary_speed_ms']} m/s',
        color: const Color(0xFF38BDF8),
      ),
      TelemetryMetric(
        label: '加速度 a',
        value: '${t['primary_accel_ms2']} m/s²',
        color: const Color(0xFF34D399),
      ),
      TelemetryMetric(
        label: '动能 Ek',
        value: '${t['kinetic_energy_j']} J',
        color: const Color(0xFFF59E0B),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final currentScene = _isCircuit ? _activeScene : _mechanicsEngine.scene;
    final isPlaying =
        _isCircuit ? _circuitEngine.isRunning : _mechanicsEngine.isRunning;

    return Scaffold(
      backgroundColor: const Color(0xFF090E1A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        elevation: 0,
        titleSpacing: 14,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: const Color(0xFF38BDF8).withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.bolt, color: Color(0xFF38BDF8), size: 18),
            ),
            const SizedBox(width: 8),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'PhysSnap 拍物成真',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                Text(
                  'AI 拍题交互式物理实验室',
                  style: TextStyle(fontSize: 10, color: Color(0xFF94A3B8)),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '查看 DSL JSON',
            onPressed: _openDslInspector,
            icon: const Icon(Icons.data_object, size: 20),
          ),
          IconButton(
            tooltip: _backendOnline ? '后端已在线' : '配置后端地址（当前离线）',
            onPressed: _openServerSettings,
            icon: Icon(
              Icons.cloud_done_outlined,
              size: 20,
              color: _backendOnline
                  ? const Color(0xFF34D399)
                  : const Color(0xFFF59E0B),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                visualDensity: VisualDensity.compact,
                backgroundColor: const Color(0xFF0284C7),
              ),
              onPressed: _openSnapSheet,
              icon: const Icon(Icons.camera_alt_outlined, size: 16),
              label: const Text('拍题', style: TextStyle(fontSize: 12)),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final canvasHeight = (constraints.maxHeight * 0.42).clamp(170.0, 320.0);
            return Column(
              children: [
                // 1. 6-Scene Quick Switcher Strip
                SizedBox(
                  height: 46,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    scrollDirection: Axis.horizontal,
                    itemCount: _presets.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final s = _presets[index];
                      final selected = s.category == _activeScene.category;
                      final label = kCategoryLabels[s.category] ?? s.title;
                      return ChoiceChip(
                        label: Text(label),
                        selected: selected,
                        visualDensity: VisualDensity.compact,
                        selectedColor: const Color(0xFF0284C7),
                        backgroundColor: const Color(0xFF1E293B),
                        labelStyle: TextStyle(
                          fontSize: 12,
                          color: selected ? Colors.white : const Color(0xFFCBD5E1),
                          fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                        ),
                        onSelected: (_) => _selectScene(s),
                      );
                    },
                  ),
                ),

                // 2. Interactive 60fps Physics / Circuit Simulation Canvas
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: SizedBox(
                    height: canvasHeight,
                    width: double.infinity,
                    child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: const Color(0xFF1E293B)),
                      borderRadius: BorderRadius.circular(16),
                    ),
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
                                  showTrails: _showTrails,
                                  onInteractionChanged: _notifyCanvasAndTelemetry,
                                ),
                        ),
                        // Top-left floating playback & overlay toolbar
                        Positioned(
                          left: 8,
                          top: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F172A).withValues(alpha: 0.84),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: const Color(0xFF334155)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _MiniToolButton(
                                  icon: isPlaying ? Icons.pause : Icons.play_arrow,
                                  tooltip: isPlaying ? '暂停' : '运行',
                                  onTap: _togglePlayPause,
                                ),
                                _MiniToolButton(
                                  icon: Icons.replay,
                                  tooltip: '重置实验',
                                  onTap: _resetSimulation,
                                ),
                                if (!_isCircuit) ...[
                                  _MiniTextButton(
                                    label: '${_mechanicsEngine.timeScale}x',
                                    onTap: _cycleTimeScale,
                                  ),
                                  _MiniTextButton(
                                    label: '矢量',
                                    active: _showVectors,
                                    onTap: () => setState(
                                      () => _showVectors = !_showVectors,
                                    ),
                                  ),
                                  _MiniTextButton(
                                    label: '轨迹',
                                    active: _showTrails,
                                    onTap: () => setState(
                                      () => _showTrails = !_showTrails,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        // Bottom-right drag hint for mechanics
                        if (!_isCircuit)
                          Positioned(
                            right: 10,
                            bottom: 8,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0F172A).withValues(alpha: 0.75),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                '可手指直接拖拽物体',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            const SizedBox(height: 8),

            // 3. Real-time Telemetry + Sparkline Strip (throttled ~12Hz via ValueListenableBuilder)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: ValueListenableBuilder<int>(
                valueListenable: _telemetryNotifier,
                builder: (_, _, _) => TelemetryStrip(
                  metrics: _buildMetrics(),
                  curvePoints: _isCircuit
                      ? _circuitEngine.currentHistory
                      : _mechanicsEngine.speedHistory,
                  curveLabel: _isCircuit ? 'I-t (mA)' : 'v-t (m/s)',
                  curveColor: _isCircuit
                      ? const Color(0xFFFACC15)
                      : const Color(0xFF38BDF8),
                ),
              ),
            ),

            const SizedBox(height: 8),

            // 4. Scrollable Parameter Sliders, Formulas & AI Physics Mentor
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
                children: [
                  // Scene Summary Card
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF111827),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF1F2937)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                currentScene.title,
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                _isCircuit ? 'Circuit MNA' : 'Box2D 60fps',
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Color(0xFF38BDF8),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          currentScene.problemSummary,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF94A3B8),
                            height: 1.4,
                          ),
                        ),
                        if (!_isCircuit && _mechanicsEngine.theoreticalHint != null) ...[
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF064E3B).withValues(alpha: 0.35),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: const Color(0xFF34D399).withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.functions,
                                  size: 14,
                                  color: Color(0xFF34D399),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    _mechanicsEngine.theoreticalHint!,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF6EE7B7),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (currentScene.keyFormulas.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: currentScene.keyFormulas.map((f) {
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0F172A),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: const Color(0xFF334155),
                                  ),
                                ),
                                child: Text(
                                  f,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11,
                                    color: Color(0xFF93C5FD),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(height: 10),

                  // Parameter Control Sliders Card
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF111827),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF1F2937)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.tune, size: 16, color: Color(0xFF38BDF8)),
                            SizedBox(width: 6),
                            Text(
                              '实验参数实时调节',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (_isCircuit)
                          ..._buildCircuitControls()
                        else
                          ..._buildMechanicsControls(currentScene),
                      ],
                    ),
                  ),

                  const SizedBox(height: 10),

                  // AI Physics Mentor Card
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF111C33), Color(0xFF132238)],
                      ),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFF38BDF8).withValues(alpha: 0.35),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.psychology_alt_outlined,
                              size: 18,
                              color: Color(0xFF38BDF8),
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              'AI 物理导师实时讲解',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const Spacer(),
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              onPressed: _loadingExplain
                                  ? null
                                  : () => _requestAiExplanation(
                                        _lastChangedParam ?? '分析当前物理状态',
                                      ),
                              icon: const Icon(Icons.auto_awesome, size: 14),
                              label: const Text('讲解当前现象', style: TextStyle(fontSize: 11.5)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (_loadingExplain)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                                SizedBox(width: 10),
                                Text(
                                  'AI 导师正在结合实时遥测数据生成原理解析...',
                                  style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                                ),
                              ],
                            ),
                          )
                        else if (_mentorReply != null) ...[
                          Text(
                            _mentorReply!.explanation,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Color(0xFFE2E8F0),
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F172A).withValues(alpha: 0.7),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '💡 探索建议：${_mentorReply!.nextSuggestion}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: Color(0xFFFDE68A),
                              ),
                            ),
                          ),
                        ] else
                          const Text(
                            '拖动上方任意参数滑块（或点击电路开关），AI 物理导师将结合实时物理遥测数据为你解析背后的力学/电学规律。',
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFF94A3B8),
                              height: 1.45,
                            ),
                          ),
                      ],
                    ),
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
          style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
        ),
      ];
    }

    return scene.controls.map((ctrl) {
      final divisions = ctrl.step > 0
          ? ((ctrl.maxValue - ctrl.minValue) / ctrl.step).round().clamp(1, 200)
          : null;
      final value = ctrl.currentValue.clamp(ctrl.minValue, ctrl.maxValue);

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                ctrl.label,
                style: const TextStyle(fontSize: 12.5, color: Color(0xFFCBD5E1)),
              ),
              const Spacer(),
              Text(
                '${value.toStringAsFixed(ctrl.step < 1 ? 2 : 1)} ${ctrl.unit}',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF38BDF8),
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
      );
    }).toList();
  }

  List<Widget> _buildCircuitControls() {
    final widgets = <Widget>[];

    for (final sw in _circuitEngine.switches) {
      widgets.add(
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(
            '开关 ${sw.id}（${sw.isClosed ? "闭合通路" : "断开断路"}）',
            style: const TextStyle(fontSize: 12.5),
          ),
          value: sw.isClosed,
          onChanged: (_) {
            final desc = _circuitEngine.toggleSwitch(sw.id);
            setState(() {});
            _notifyCanvasAndTelemetry();
            unawaited(_requestAiExplanation(desc));
          },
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
                Text('电源 ${src.id} 电压', style: const TextStyle(fontSize: 12.5)),
                const Spacer(),
                Text(
                  '${val.toStringAsFixed(1)} V',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFFCA5A5),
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
                Text('电阻 ${res.id} 阻值', style: const TextStyle(fontSize: 12.5)),
                const Spacer(),
                Text(
                  '${val.toStringAsFixed(0)} Ω  (分压 ${res.voltageDropV.abs().toStringAsFixed(1)}V)',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFFDE68A),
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

class _MiniToolButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _MiniToolButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, size: 17, color: Colors.white),
        ),
      ),
    );
  }
}

class _MiniTextButton extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _MiniTextButton({
    required this.label,
    this.active = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: active
              ? const Color(0xFF0284C7).withValues(alpha: 0.45)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: active ? const Color(0xFF7DD3FC) : const Color(0xFFCBD5E1),
          ),
        ),
      ),
    );
  }
}
