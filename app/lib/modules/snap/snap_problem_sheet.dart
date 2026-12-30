import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/physics_scene.dart';
import '../../core/services/api_service.dart';
import '../../core/theme/manim_theme.dart';
import '../simulation/presets/preset_scenes.dart';

class SnapProblemResult {
  final PhysicsSceneDSL scene;
  final String hint;
  final Uint8List? image;

  const SnapProblemResult({required this.scene, required this.hint, this.image});
}

class SnapProblemSheet extends StatefulWidget {
  final PhysSnapApiService apiService;
  final String initialCategory;

  const SnapProblemSheet({
    super.key,
    required this.apiService,
    required this.initialCategory,
  });

  @override
  State<SnapProblemSheet> createState() => _SnapProblemSheetState();
}

class _SnapProblemSheetState extends State<SnapProblemSheet> {
  final TextEditingController _hintController = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  Uint8List? _imageBytes;
  String? _fileName;
  late String _fallbackCategory;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fallbackCategory = widget.initialCategory;
  }

  @override
  void dispose() {
    _hintController.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        _imageBytes = bytes;
        _fileName = picked.name;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '打开相机/相册失败：$e';
      });
    }
  }

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final hint = _hintController.text.trim();
      final image = _imageBytes;
      final scene = await widget.apiService.analyzeProblem(
        imageBytes: image,
        fileName: _fileName,
        hintText: hint,
        fallbackCategory: _fallbackCategory,
      );
      if (!mounted) return;
      Navigator.of(context).pop(SnapProblemResult(scene: scene, hint: hint, image: image));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = '建模失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      decoration: const BoxDecoration(
        color: ManimColors.bg,
        border: Border(top: BorderSide(color: ManimColors.line)),
      ),
      padding: EdgeInsets.fromLTRB(20, 18, 20, 22 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'VLM SCENE COMPILER',
                        style: TextStyle(
                          fontSize: 10,
                          letterSpacing: 2.2,
                          fontWeight: FontWeight.w600,
                          color: ManimColors.teal,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        '拍题物理建模',
                        style: TextStyle(
                          fontFamily: 'serif',
                          fontSize: 22,
                          color: ManimColors.ink,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, color: ManimColors.muted, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              '拍摄课本或试卷物理题，或直接输入题干条件。后端将通过 Qwen3-VL 编译为标准化 PhysicsSceneDSL，经自愈校验后在本地 60fps 引擎中运行。',
              style: TextStyle(
                fontSize: 12.5,
                color: ManimColors.muted,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: ManimColors.ink,
                      side: const BorderSide(color: ManimColors.line),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(ManimTheme.radius),
                      ),
                    ),
                    onPressed: _submitting ? null : () => _pickImage(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt_outlined, size: 17, color: ManimColors.teal),
                    label: const Text('拍照识题', style: TextStyle(fontSize: 13)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: ManimColors.ink,
                      side: const BorderSide(color: ManimColors.line),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(ManimTheme.radius),
                      ),
                    ),
                    onPressed: _submitting ? null : () => _pickImage(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined, size: 17, color: ManimColors.gold),
                    label: const Text('从相册选图', style: TextStyle(fontSize: 13)),
                  ),
                ),
              ],
            ),
            if (_imageBytes != null) ...[
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  border: Border.all(color: ManimColors.line),
                  borderRadius: BorderRadius.circular(ManimTheme.radius),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(ManimTheme.radius),
                  child: Stack(
                    children: [
                      Image.memory(
                        _imageBytes!,
                        height: 140,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                      Positioned(
                        right: 6,
                        top: 6,
                        child: InkWell(
                          onTap: () => setState(() => _imageBytes = null),
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: ManimColors.bg.withValues(alpha: 0.8),
                              border: Border.all(color: ManimColors.line),
                              borderRadius: BorderRadius.circular(2),
                            ),
                            child: const Icon(Icons.close, size: 15, color: ManimColors.ink),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            TextField(
              controller: _hintController,
              maxLines: 3,
              style: const TextStyle(color: ManimColors.ink, fontSize: 13),
              decoration: const InputDecoration(
                labelText: '题目文字描述 / 补充条件（可选）',
                hintText: '例如：质量为 4kg 的木块放在倾角 37° 的粗糙斜面上，动摩擦因数 0.3...',
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'OFFLINE FALLBACK TEMPLATE · 兜底实验类别',
              style: TextStyle(
                fontSize: 9.5,
                letterSpacing: 1.5,
                color: ManimColors.muted,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: kCategoryLabels.entries.map((entry) {
                final selected = _fallbackCategory == entry.key;
                return InkWell(
                  onTap: _submitting
                      ? null
                      : () => setState(() => _fallbackCategory = entry.key),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: selected ? ManimColors.activeSurface : Colors.transparent,
                      border: Border.all(
                        color: selected ? ManimColors.activeBorder : ManimColors.line,
                      ),
                      borderRadius: BorderRadius.circular(ManimTheme.radius),
                    ),
                    child: Text(
                      entry.value,
                      style: TextStyle(
                        fontSize: 12,
                        color: selected ? ManimColors.teal : ManimColors.muted,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: const TextStyle(color: ManimColors.coral, fontSize: 12),
              ),
            ],
            const SizedBox(height: 18),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: ManimColors.gold,
                foregroundColor: ManimColors.bg,
                side: BorderSide.none,
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
              onPressed: _submitting ? null : _submit,
              icon: _submitting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: ManimColors.bg,
                      ),
                    )
                  : const Icon(Icons.auto_awesome, size: 17),
              label: Text(
                _submitting ? '正在编译物理场景 DSL...' : '生成可交互物理仿真',
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
