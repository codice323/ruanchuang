import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/physics_scene.dart';
import '../../core/services/api_service.dart';
import '../../core/theme/manim_theme.dart';
import '../lab_ui/widgets/studio_navigation.dart';
import '../simulation/simulation_port.dart';
import 'problem_crop_page.dart';

class SnapProblemResult {
  final PhysicsSceneDSL scene;
  final String hint;
  final Uint8List? image;

  const SnapProblemResult({
    required this.scene,
    required this.hint,
    this.image,
  });
}

class SnapProblemSheet extends StatefulWidget {
  final String baseUrl;
  final String initialCategory;

  const SnapProblemSheet({
    super.key,
    required this.baseUrl,
    required this.initialCategory,
  });

  @override
  State<SnapProblemSheet> createState() => _SnapProblemSheetState();
}

class _SnapProblemSheetState extends State<SnapProblemSheet> {
  final _hint = TextEditingController();
  final _picker = ImagePicker();

  ProblemCropResult? _image;
  http.Client? _recognition;
  late String _fallbackCategory = widget.initialCategory;
  bool _picking = false;
  bool _confirming = false;
  String? _error;

  bool get _busy => _picking || _recognition != null || _confirming;
  bool get _canSubmit =>
      !_busy && (_image != null || _hint.text.trim().isNotEmpty);

  @override
  void dispose() {
    _recognition?.close();
    _hint.dispose();
    super.dispose();
  }

  Future<Uint8List?> _pick(ImageSource source) async {
    final image = await _picker.pickImage(source: source);
    return image?.readAsBytes();
  }

  Future<void> _editImage([ImageSource? source]) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final original = source == null ? _image?.original : await _pick(source);
      if (!mounted ||
          original == null ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final result = await Navigator.of(context).push<ProblemCropResult>(
        MaterialPageRoute(
          builder: (_) => ProblemCropPage(
            original: original,
            initialCrop: source == null
                ? _image!.cropped.crop
                : const ProblemCrop(),
            pickImage: _pick,
          ),
        ),
      );
      if (mounted && result != null) setState(() => _image = result);
    } catch (_) {
      if (mounted) setState(() => _error = '打开相机或相册失败，请重试');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _cancelRecognition() {
    final client = _recognition;
    if (client == null) return;
    setState(() => _recognition = null);
    client.close();
  }

  Future<void> _submit() async {
    if (!_canSubmit) return;
    FocusScope.of(context).unfocus();
    final hint = _hint.text.trim();
    final selected = _image;
    final client = http.Client();
    setState(() {
      _recognition = client;
      _error = null;
    });

    PhysicsSceneDSL? scene;
    try {
      final service = PhysSnapApiService(
        baseUrl: widget.baseUrl,
        client: client,
      );
      scene = await service.analyzeProblem(
        imageBytes: selected?.cropped.bytes,
        fileName: selected == null ? null : 'problem-crop.png',
        hintText: hint,
        fallbackCategory: _fallbackCategory,
      );
    } catch (_) {
      if (mounted && _recognition == client) {
        setState(() => _error = '识别失败，图片和题干已保留，请重试');
      }
    } finally {
      if (_recognition == client) client.close();
    }

    if (!mounted || _recognition != client) return;
    setState(() {
      _recognition = null;
      _confirming = scene != null;
    });
    if (scene == null) return;
    final result = scene;
    final decision = await Navigator.of(context).push<_RecognitionAction>(
      MaterialPageRoute(
        builder: (_) =>
            _RecognitionPage(scene: result, cropped: selected?.cropped.bytes),
      ),
    );
    if (!mounted) return;
    setState(() => _confirming = false);
    switch (decision) {
      case _RecognitionAction.retry:
        await _submit();
      case _RecognitionAction.enter:
        Navigator.of(context).pop(
          SnapProblemResult(
            scene: result,
            hint: hint,
            image: selected?.original,
          ),
        );
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) return;
      _recognition?.close();
      _recognition = null;
    },
    child: _buildForm(context),
  );

  Widget _buildForm(BuildContext context) {
    final image = _image;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          14,
          20,
          18 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '拍题物理建模',
                    style: TextStyle(
                      fontFamily: 'serif',
                      fontSize: 22,
                      color: ManimColors.ink,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '关闭拍题',
                  onPressed: () {
                    _cancelRecognition();
                    Navigator.of(context).pop();
                  },
                  icon: const Icon(Icons.close, size: 20),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _editImage(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined, size: 17),
                  label: Text(image == null ? '拍照识题' : '重新拍摄'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _editImage(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined, size: 17),
                  label: Text(image == null ? '从相册选图' : '替换图片'),
                ),
              ],
            ),
            if (image != null) ...[
              const SizedBox(height: 8),
              _ImagePreview(bytes: image.cropped.bytes, enabled: !_busy),
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: _busy ? null : _editImage,
                    child: const Text('再次裁剪'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _image = null;
                            _error = null;
                          }),
                    child: const Text('删除图片'),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            TextField(
              controller: _hint,
              readOnly: _busy,
              maxLines: 3,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(color: ManimColors.ink, fontSize: 13),
              decoration: const InputDecoration(
                labelText: '题目文字描述 / 补充条件（可选）',
                hintText: '例如：质量为 4 kg 的木块放在倾角 37° 的粗糙斜面上',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _fallbackCategory,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '离线模板类别'),
              items: [
                if (!kCategoryLabels.containsKey(_fallbackCategory))
                  DropdownMenuItem(
                    value: _fallbackCategory,
                    child: Text(_fallbackCategory),
                  ),
                for (final item in kCategoryLabels.entries)
                  DropdownMenuItem(value: item.key, child: Text(item.value)),
              ],
              onChanged: _busy
                  ? null
                  : (category) {
                      if (category != null) {
                        setState(() => _fallbackCategory = category);
                      }
                    },
            ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  error,
                  style: const TextStyle(color: ManimColors.coral),
                ),
              ),
            const SizedBox(height: 12),
            if (_recognition != null) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              const Text('正在识别并生成实验场景…'),
              TextButton(
                onPressed: _cancelRecognition,
                child: const Text('取消识别'),
              ),
            ] else
              FilledButton.icon(
                onPressed: _canSubmit ? _submit : null,
                icon: const Icon(Icons.auto_awesome, size: 17),
                label: Text(_error == null ? '生成可交互物理仿真' : '重试识别'),
              ),
          ],
        ),
      ),
    );
  }
}

enum _RecognitionAction { retry, enter }

class _RecognitionPage extends StatelessWidget {
  final PhysicsSceneDSL scene;
  final Uint8List? cropped;

  const _RecognitionPage({required this.scene, required this.cropped});

  bool get _offline => scene.validationNotes.any(
    (note) => note.contains('离线') && note.contains('模板'),
  );

  List<({String label, String value})> get _parameters {
    if (scene.engine == 'circuit_js') {
      final circuit = CircuitEngine(scene.circuitNetlist);
      return [
        for (final source in circuit.voltageSources)
          (label: '${source.id} 电压', value: '${source.value} V'),
        for (final resistor in circuit.resistors)
          (label: '${resistor.id} 电阻', value: '${resistor.value} Ω'),
        for (final item in circuit.switches)
          (label: '${item.id} 开关', value: item.isClosed ? '闭合' : '断开'),
      ];
    }
    return [
      if (scene.controls.isEmpty)
        (label: '重力加速度', value: '${scene.world.gravity} m/s²'),
      for (final parameter in scene.controls)
        (
          label: parameter.label,
          value: '${parameter.currentValue} ${parameter.unit}'.trimRight(),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: ManimColors.bg,
    appBar: StudioAppBar(subtitle: '确认识别结果'),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
        children: [
          if (_offline)
            const Text(
              '离线模板，请核对参数。当前配置来自本地模板。',
              style: TextStyle(color: ManimColors.gold),
            ),
          Text(
            kCategoryLabels[scene.category] ?? scene.category,
            style: const TextStyle(color: ManimColors.teal),
          ),
          Text(
            scene.title,
            style: const TextStyle(
              fontFamily: 'serif',
              fontSize: 22,
              color: ManimColors.ink,
            ),
          ),
          if (cropped case final bytes?) ...[
            const SizedBox(height: 12),
            _ImagePreview(bytes: bytes),
          ],
          if (scene.problemSummary.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              _offline ? '模板说明' : '题目摘要',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            Text(scene.problemSummary),
          ],
          const SizedBox(height: 14),
          const Text('关键物理参数', style: TextStyle(fontWeight: FontWeight.w600)),
          for (final parameter in _parameters)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(parameter.label),
              trailing: Text(
                parameter.value,
                style: const TextStyle(color: ManimColors.gold),
              ),
            ),
        ],
      ),
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () =>
                    Navigator.pop(context, _RecognitionAction.retry),
                child: const Text('重新识别'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                onPressed: () =>
                    Navigator.pop(context, _RecognitionAction.enter),
                child: const Text('进入实验'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ImagePreview extends StatelessWidget {
  final Uint8List bytes;
  final bool enabled;

  const _ImagePreview({required this.bytes, this.enabled = true});

  @override
  Widget build(BuildContext context) => Material(
    color: ManimColors.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(ManimTheme.radius),
      side: const BorderSide(color: ManimColors.line),
    ),
    child: InkWell(
      onTap: enabled
          ? () => showDialog<void>(
              context: context,
              builder: (_) => Dialog(
                child: InteractiveViewer(
                  minScale: 1,
                  maxScale: 5,
                  child: Image.memory(bytes, fit: BoxFit.contain),
                ),
              ),
            )
          : null,
      child: SizedBox(
        height: 128,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.memory(bytes, fit: BoxFit.contain, semanticLabel: '裁剪后的题目图片'),
            const Positioned(
              right: 8,
              bottom: 8,
              child: Icon(Icons.zoom_in, color: ManimColors.gold),
            ),
          ],
        ),
      ),
    ),
  );
}
