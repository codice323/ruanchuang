import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../data/preset_scenes.dart';
import '../models/physics_scene.dart';
import '../services/api_service.dart';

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
      final scene = await widget.apiService.analyzeProblem(
        imageBytes: _imageBytes,
        fileName: _fileName,
        hintText: _hintController.text.trim(),
        fallbackCategory: _fallbackCategory,
      );
      if (!mounted) return;
      Navigator.of(context).pop<PhysicsSceneDSL>(scene);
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
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.auto_awesome, color: Color(0xFF38BDF8)),
                const SizedBox(width: 8),
                const Text(
                  '拍题 AI 物理建模',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              '拍摄课本/试卷中的物理题，或直接输入题目文字描述，系统将通过 VLM 生成 PhysicsSceneDSL 并在本地 60fps 仿真。',
              style: TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _submitting ? null : () => _pickImage(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: const Text('拍照识题'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _submitting ? null : () => _pickImage(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('从相册选图'),
                  ),
                ),
              ],
            ),
            if (_imageBytes != null) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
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
                      child: CircleAvatar(
                        radius: 16,
                        backgroundColor: Colors.black54,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          iconSize: 16,
                          onPressed: () => setState(() => _imageBytes = null),
                          icon: const Icon(Icons.close, color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _hintController,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: '题目文字描述 / 补充条件（可选）',
                hintText: '例如：质量为 3kg 的木块放在倾角 37° 的粗糙斜面上，动摩擦因数 0.2...',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              '离线 / Mock 兜底实验类型',
              style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: kCategoryLabels.entries.map((entry) {
                final selected = _fallbackCategory == entry.key;
                return ChoiceChip(
                  label: Text(entry.value),
                  selected: selected,
                  onSelected: _submitting
                      ? null
                      : (_) => setState(() => _fallbackCategory = entry.key),
                );
              }).toList(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _submitting ? null : _submit,
              icon: _submitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.science_outlined),
              label: Text(_submitting ? '正在识别并构建物理模型...' : '立即生成可交互仿真'),
            ),
          ],
        ),
      ),
    );
  }
}
