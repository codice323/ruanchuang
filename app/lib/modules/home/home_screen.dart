import 'package:material_ui/material_ui.dart';

import '../../core/models/app_settings.dart';
import '../../core/services/api_service.dart';
import '../../core/theme/manim_theme.dart';
import '../lab_ui/lab_screen.dart';
import '../notebook/notebook_screen.dart';
import '../notebook/notebook_store.dart';
import '../snap/snap_problem_sheet.dart';

/// Launch screen: two feature entries + global settings.
/// Snap entry runs the full problem-to-scene flow; settings persist via
/// [AppSettings] and drive backend requests.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final TextEditingController _backendUrlCtrl;
  late final TextEditingController _modelBaseUrlCtrl;
  late final TextEditingController _modelApiKeyCtrl;
  late final TextEditingController _modelNameCtrl;

  int _notebookCount = 0;

  @override
  void initState() {
    super.initState();
    _refreshNotebookCount();
    _backendUrlCtrl = TextEditingController(text: AppSettings.backendUrl);
    _modelBaseUrlCtrl = TextEditingController(text: AppSettings.modelApiBaseUrl);
    _modelApiKeyCtrl = TextEditingController(text: AppSettings.modelApiKey);
    _modelNameCtrl = TextEditingController(text: AppSettings.modelName);
  }

  @override
  void dispose() {
    _backendUrlCtrl.dispose();
    _modelBaseUrlCtrl.dispose();
    _modelApiKeyCtrl.dispose();
    _modelNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveSettings() async {
    final backend = _backendUrlCtrl.text.trim();
    AppSettings.backendUrl =
        backend.isEmpty ? PhysSnapApiService.defaultBaseUrl() : backend;
    AppSettings.modelApiBaseUrl = _modelBaseUrlCtrl.text.trim();
    AppSettings.modelApiKey = _modelApiKeyCtrl.text.trim();
    AppSettings.modelName = _modelNameCtrl.text.trim();
    await AppSettings.persist();
    if (!mounted) return;
    // Reflect the normalized value (empty backend falls back to default).
    _backendUrlCtrl.text = AppSettings.backendUrl;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('设置已保存'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _refreshNotebookCount() async {
    try {
      final result = await NotebookStore.instance.list();
      if (mounted) setState(() => _notebookCount = result.questions.length);
    } catch (_) {
      // The notebook list offers retry if the local store is unavailable.
    }
  }

  Future<void> _openSnapFlow() async {
    final result = await showModalBottomSheet<SnapProblemResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: ManimColors.bg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
      builder: (_) => SnapProblemSheet(
        apiService: PhysSnapApiService(baseUrl: AppSettings.backendUrl),
        initialCategory: 'inclined_plane',
      ),
    );
    if (result != null && mounted) {
      await _pushLab(LabScreen(initialScene: result.scene, source: result));
    }
  }

  Future<void> _pushLab(LabScreen screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    await _refreshNotebookCount();
  }

  Future<void> _openLab() => _pushLab(const LabScreen());

  Future<void> _openNotebook() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => NotebookScreen(
        openSnap: _openSnapFlow,
        openLab: _openLab,
        openExperiment: (question, experiment) => _pushLab(
          LabScreen(question: question, experiment: experiment),
        ),
      ),
    ));
    await _refreshNotebookCount();
  }

  /// One-shot staggered entrance: fade + gentle rise, no looping motion.
  Widget _entrance(int index, Widget child) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 350 + index * 80),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - t)),
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ManimColors.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
          children: [
            _entrance(0, _buildBrandRow()),
            const SizedBox(height: 34),
            _entrance(1, _buildHero()),
            const SizedBox(height: 26),
            _entrance(
              2,
              _buildEntryCard(
                number: '01',
                title: '拍题',
                description: '拍照识别题目，自动生成解答',
                icon: Icons.camera_alt_outlined,
                accent: ManimColors.gold,
                onTap: _openSnapFlow,
              ),
            ),
            const SizedBox(height: 10),
            _entrance(
              3,
              _buildEntryCard(
                number: '02',
                title: '仿真场景',
                description: '经典物理实验，实时交互仿真',
                icon: Icons.science_outlined,
                accent: ManimColors.teal,
                onTap: _openLab,
              ),
            ),
            const SizedBox(height: 10),
            _entrance(4, _buildEntryCard(
              number: '03',
              title: '错题实验本',
              description: _notebookCount == 0 ? '保存实验，随时回来重做' : '已收录 $_notebookCount 道题 · 继续复习',
              icon: Icons.menu_book_outlined,
              accent: ManimColors.violet,
              onTap: _openNotebook,
            )),
            const SizedBox(height: 24),
            const Divider(height: 1, color: ManimColors.line),
            const SizedBox(height: 18),
            _entrance(5, _buildSettingsSection()),
          ],
        ),
      ),
    );
  }

  Widget _buildBrandRow() {
    return Row(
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
        const Icon(Icons.north_east, size: 14, color: ManimColors.gold),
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
    );
  }

  Widget _buildHero() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'AI PHYSICS LAB · 拍题即仿真',
          style: TextStyle(
            fontSize: 9.5,
            letterSpacing: 2.0,
            fontWeight: FontWeight.w600,
            color: ManimColors.teal,
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          '拍物成真',
          style: TextStyle(
            fontFamily: 'serif',
            fontSize: 34,
            fontWeight: FontWeight.w500,
            color: ManimColors.ink,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          '拍下一道物理题，把它变成可以动手玩的实时实验。',
          style: TextStyle(
            fontSize: 12.5,
            color: ManimColors.muted,
            height: 1.55,
          ),
        ),
      ],
    );
  }

  Widget _buildSettingsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'GLOBAL SETTINGS · 全局设置',
          style: TextStyle(
            fontSize: 9.5,
            letterSpacing: 2.0,
            fontWeight: FontWeight.w600,
            color: ManimColors.teal,
          ),
        ),
        const SizedBox(height: 12),
        _buildField(
          key: const Key('backend_url_field'),
          label: 'FastAPI 后端地址',
          controller: _backendUrlCtrl,
        ),
        const SizedBox(height: 12),
        _buildField(
          key: const Key('model_base_url_field'),
          label: '模型接口地址',
          controller: _modelBaseUrlCtrl,
        ),
        const SizedBox(height: 12),
        _buildField(
          key: const Key('model_api_key_field'),
          label: '模型 API 密钥',
          controller: _modelApiKeyCtrl,
          obscure: true,
        ),
        const SizedBox(height: 12),
        _buildField(
          key: const Key('model_name_field'),
          label: '模型名称',
          controller: _modelNameCtrl,
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const Key('save_settings_button'),
            onPressed: _saveSettings,
            child: const Text('保存设置'),
          ),
        ),
      ],
    );
  }

  Widget _buildField({
    required Key key,
    required String label,
    required TextEditingController controller,
    bool obscure = false,
  }) {
    return TextField(
      key: key,
      controller: controller,
      obscureText: obscure,
      style: const TextStyle(fontSize: 13, color: ManimColors.ink),
      decoration: InputDecoration(labelText: label),
    );
  }

  Widget _buildEntryCard({
    required String number,
    required String title,
    required String description,
    required IconData icon,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(ManimTheme.radius),
      splashColor: accent.withValues(alpha: 0.10),
      highlightColor: accent.withValues(alpha: 0.06),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: ManimColors.activeSurface,
          border: Border.all(color: accent.withValues(alpha: 0.55)),
          borderRadius: BorderRadius.circular(ManimTheme.radius),
        ),
        child: Row(
          children: [
            Icon(icon, size: 21, color: accent),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        number,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: accent,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 7),
                      Flexible(child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: ManimColors.ink,
                        ),
                      )),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    description,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: ManimColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.north_east, size: 14, color: accent.withValues(alpha: 0.8)),
          ],
        ),
      ),
    );
  }
}
