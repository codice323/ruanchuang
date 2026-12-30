import 'package:material_ui/material_ui.dart';

import '../../core/theme/manim_theme.dart';
import 'notebook_store.dart';

typedef NotebookSave = Future<NotebookQuestion> Function(
  String name,
  String note,
);

Future<NotebookQuestion?> showNotebookEditor(
  BuildContext context, {
  required String title,
  required String name,
  required String nameLabel,
  required String noteLabel,
  required String submit,
  required NotebookSave save,
  String note = '',
  List<String> preview = const [],
  String? alternativeLabel,
  VoidCallback? alternative,
}) => showModalBottomSheet<NotebookQuestion>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: ManimColors.surface,
  builder: (context) => _NotebookEditor(
    title: title,
    name: name,
    nameLabel: nameLabel,
    noteLabel: noteLabel,
    note: note,
    submit: submit,
    save: save,
    preview: preview,
    alternativeLabel: alternativeLabel,
    alternative: alternative,
  ),
);

class _NotebookEditor extends StatefulWidget {
  final String title;
  final String name;
  final String nameLabel;
  final String noteLabel;
  final String note;
  final String submit;
  final NotebookSave save;
  final List<String> preview;
  final String? alternativeLabel;
  final VoidCallback? alternative;

  const _NotebookEditor({
    required this.title,
    required this.name,
    required this.nameLabel,
    required this.noteLabel,
    required this.note,
    required this.submit,
    required this.save,
    required this.preview,
    this.alternativeLabel,
    this.alternative,
  });

  @override
  State<_NotebookEditor> createState() => _NotebookEditorState();
}

class _NotebookEditorState extends State<_NotebookEditor> {
  late final _name = TextEditingController(text: widget.name);
  late final _note = TextEditingController(text: widget.note);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请输入${widget.nameLabel}');
      return;
    }
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      final result = await widget.save(name, _note.text.trim());
      if (mounted) Navigator.of(context).pop(result);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '保存失败，请重试';
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: _saving ? null : () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _name,
              enabled: !_saving,
              decoration: InputDecoration(labelText: widget.nameLabel),
            ),
            for (final line in widget.preview)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  line,
                  style: const TextStyle(color: ManimColors.gold),
                ),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: _note,
              enabled: !_saving,
              maxLines: 3,
              decoration: InputDecoration(labelText: widget.noteLabel),
            ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _saving ? null : _submit,
              child: Text(_saving ? '正在保存…' : widget.submit),
            ),
            if (widget.alternativeLabel case final label?)
              TextButton(
                onPressed: _saving ? null : widget.alternative,
                child: Text(label),
              ),
          ],
        ),
      ),
    ),
  );
}
