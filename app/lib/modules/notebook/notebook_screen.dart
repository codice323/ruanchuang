import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/manim_theme.dart';
import '../lab_ui/widgets/studio_navigation.dart';
import '../simulation/simulation_port.dart';
import 'notebook_editor.dart';
import 'notebook_store.dart';

typedef OpenExperiment = Future<void> Function(
  NotebookQuestion question,
  NotebookExperiment experiment,
);

class NotebookScreen extends StatefulWidget {
  final Future<void> Function() openSnap;
  final Future<void> Function() openLab;
  final OpenExperiment openExperiment;

  const NotebookScreen({
    super.key,
    required this.openSnap,
    required this.openLab,
    required this.openExperiment,
  });

  @override
  State<NotebookScreen> createState() => _NotebookScreenState();
}

const _contentPadding = EdgeInsets.fromLTRB(16, 14, 16, 26);

class _NotebookScreenState extends State<NotebookScreen> {
  static final _presetCategories = {
    for (final scene in buildDefaultPresetScenes())
      scene.category: kCategoryLabels[scene.category] ?? scene.title,
  };

  final _search = TextEditingController();
  late var _entries = NotebookStore.instance.list();
  String? _category;
  bool _showSearch = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    final entries = NotebookStore.instance.list();
    setState(() {
      _entries = entries;
    });
  }

  Future<void> _open(Future<void> Function() action) async {
    await action();
    _refresh();
  }

  void _clearFilters() {
    setState(() {
      _search.clear();
      _category = null;
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _entries,
    builder: (context, snapshot) {
      final questions = snapshot.data?.questions ?? [];
      final term = _search.text.trim().toLowerCase();
      final visible = questions
          .where(
            (item) =>
                (_category == null || item.category == _category) &&
                [
                  item.title,
                  item.hint,
                  item.summary,
                  item.note,
                ].any((value) => value.toLowerCase().contains(term)),
          )
          .toList();
      final extraCategories = {
        for (final item in questions)
          if (!_presetCategories.containsKey(item.category))
            item.category: item.categoryLabel,
      };
      return Scaffold(
        backgroundColor: ManimColors.bg,
        appBar: StudioAppBar(
          subtitle: '错题实验本 · ${questions.length}',
          actions: [
            IconButton(
              tooltip: _showSearch ? '关闭搜索' : '搜索',
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _showSearch = !_showSearch),
              icon: Icon(
                _showSearch ? Icons.close : Icons.search,
                size: 18,
                color: _showSearch ? ManimColors.teal : ManimColors.ink,
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              StudioCategoryRail(
                tabs: [
                  _filter('全部', null),
                  for (final (index, category)
                      in _presetCategories.entries.indexed)
                    _filter(category.value, category.key, number: index + 1),
                  for (final category in extraCategories.entries)
                    _filter(category.value, category.key),
                ],
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: _showSearch
                    ? Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: TextField(
                          controller: _search,
                          autofocus: true,
                          onChanged: (_) => setState(() {}),
                          style: const TextStyle(
                            fontSize: 13,
                            color: ManimColors.ink,
                          ),
                          decoration: const InputDecoration(
                            labelText: '搜索题目或笔记',
                            prefixIcon: Icon(Icons.search, size: 18),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              if ((snapshot.data?.unreadable ?? 0) > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    '有 ${snapshot.data!.unreadable} 道题的记录无法读取，原数据已保留。',
                  ),
                ),
              Expanded(
                child: Stack(
                  children: [
                    ListView.separated(
                      key: const PageStorageKey('notebook-question-list'),
                      padding: _contentPadding,
                      itemCount: visible.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (_, index) {
                        final item = visible[index];
                        return _QuestionCard(
                          question: item,
                          open: () => _open(
                            () => Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) => NotebookDetailScreen(
                                  question: item,
                                  openExperiment: widget.openExperiment,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    if (snapshot.connectionState == ConnectionState.waiting &&
                        !snapshot.hasData)
                      const Center(child: CircularProgressIndicator())
                    else if (snapshot.hasError)
                      Center(
                        child: TextButton(
                          onPressed: _refresh,
                          child: const Text('读取失败，点击重试'),
                        ),
                      )
                    else if (visible.isEmpty)
                      Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              term.isNotEmpty || _category != null
                                  ? '没有符合条件的题目'
                                  : '还没有收录题目',
                            ),
                            if (term.isNotEmpty || _category != null)
                              TextButton(
                                onPressed: _clearFilters,
                                child: const Text('清除筛选'),
                              )
                            else
                              Wrap(
                                spacing: 8,
                                children: [
                                  TextButton(
                                    onPressed: () => _open(widget.openSnap),
                                    child: const Text('去拍题'),
                                  ),
                                  TextButton(
                                    onPressed: () => _open(widget.openLab),
                                    child: const Text('去仿真'),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  StudioCategoryTab _filter(String label, String? category, {int? number}) =>
      StudioCategoryTab(
        label: label,
        number: number,
        selected: _category == category,
        onTap: () => setState(() => _category = category),
      );
}

class _QuestionCard extends StatelessWidget {
  final NotebookQuestion question;
  final VoidCallback open;
  const _QuestionCard({required this.question, required this.open});

  @override
  Widget build(BuildContext context) => Material(
    color: ManimColors.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(ManimTheme.radius),
      side: const BorderSide(color: ManimColors.line),
    ),
    child: InkWell(
      onTap: open,
      borderRadius: BorderRadius.circular(ManimTheme.radius),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${question.categoryLabel} · ${question.source}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: ManimColors.teal,
                    ),
                  ),
                ),
                Text(
                  notebookDate(question.updatedAt),
                  style: const TextStyle(
                    fontSize: 12,
                    color: ManimColors.muted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              question.title,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: ManimColors.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              [
                question.original.summary,
                '共 ${question.experiments.length} 次实验',
              ].where((part) => part.isNotEmpty).join(' · '),
              style: const TextStyle(fontSize: 12.5, color: ManimColors.gold),
            ),
            if (question.note.isNotEmpty)
              Text(
                question.note,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: ManimColors.muted),
              ),
          ],
        ),
      ),
    ),
  );
}

class NotebookDetailScreen extends StatefulWidget {
  final NotebookQuestion question;
  final OpenExperiment openExperiment;
  const NotebookDetailScreen({
    super.key,
    required this.question,
    required this.openExperiment,
  });

  @override
  State<NotebookDetailScreen> createState() => _NotebookDetailScreenState();
}

class _NotebookDetailScreenState extends State<NotebookDetailScreen> {
  final _store = NotebookStore.instance;
  late var _question = widget.question;
  late final _image = _store.image(widget.question.id);
  bool _deleting = false;

  void _message(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _replay(NotebookExperiment experiment) async {
    await widget.openExperiment(_question, experiment);
    if (!mounted) return;
    try {
      final updated = await _store.read(_question.id);
      if (mounted && updated != null) setState(() => _question = updated);
    } catch (_) {
      _message('刷新题目失败');
    }
  }

  Future<NotebookQuestion> _save(NotebookQuestion question) async {
    await _store.save(question);
    return question;
  }

  Future<void> _editQuestion() async {
    final updated = await showNotebookEditor(
      context,
      title: '编辑题目',
      name: _question.title,
      note: _question.note,
      nameLabel: '题目名称',
      noteLabel: '错因笔记',
      submit: '保存',
      save: (name, note) => _save(_question.edit(title: name, note: note)),
    );
    if (mounted && updated != null) setState(() => _question = updated);
  }

  Future<void> _editExperiment(NotebookExperiment experiment) async {
    final updated = await showNotebookEditor(
      context,
      title: '编辑实验',
      name: experiment.name,
      note: experiment.observation,
      nameLabel: '实验名称',
      noteLabel: '本次观察',
      submit: '保存',
      save: (name, note) => _save(
        _question.edit(
          experiments: [
            for (final item in _question.experiments)
              item.id == experiment.id ? item.edit(name, note) : item,
          ],
        ),
      ),
    );
    if (mounted && updated != null) setState(() => _question = updated);
  }

  Future<void> _delete([NotebookExperiment? experiment]) async {
    if (_deleting) return;
    final whole = experiment == null;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(whole ? '删除整道题？' : '删除这次实验？'),
        content: Text(
          whole
              ? '将删除 ${_question.experiments.length} 次实验${_question.hasImage ? '和原题图片' : ''}。'
              : '将删除「${experiment.name}」。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _deleting = true);
    try {
      if (whole) {
        await _store.delete(_question.id);
        if (mounted) Navigator.pop(context);
      } else {
        final updated = await _save(
          _question.edit(
            experiments: [
              for (final item in _question.experiments)
                if (item.id != experiment.id) item,
            ],
          ),
        );
        if (mounted) setState(() => _question = updated);
      }
    } catch (_) {
      _message('删除失败，请重试');
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  void _showImage(Uint8List bytes) => showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      child: InteractiveViewer(child: Image.memory(bytes, fit: BoxFit.contain)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final original = _question.experiments.first;
    final attempts = _question.experiments.skip(1).toList()
      ..sort((a, b) => b.savedAt.compareTo(a.savedAt));
    return Scaffold(
      backgroundColor: ManimColors.bg,
      appBar: StudioAppBar(
        subtitle: '错题实验本',
        actions: [
          PopupMenuButton<String>(
            enabled: !_deleting,
            onSelected: (choice) =>
                choice == 'edit' ? _editQuestion() : _delete(),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: Text('改名或编辑错因')),
              PopupMenuItem(value: 'delete', child: Text('删除整题')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: _contentPadding,
        children: [
          Text(
            '${_question.categoryLabel} · ${_question.source}',
            style: const TextStyle(fontSize: 12, color: ManimColors.teal),
          ),
          const SizedBox(height: 6),
          Text(
            _question.title,
            style: const TextStyle(
              fontSize: 20,
              fontFamily: 'serif',
              fontWeight: FontWeight.w600,
              color: ManimColors.ink,
            ),
          ),
          const SizedBox(height: 10),
          if (_question.offline)
            const Text('离线模板，请核对参数', style: TextStyle(color: ManimColors.gold)),
          if (_question.hasImage)
            FutureBuilder(
              future: _image,
              builder: (context, snapshot) {
                final bytes = snapshot.data;
                if (bytes != null) {
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: InkWell(
                      onTap: () => _showImage(bytes),
                      child: Image.memory(
                        bytes,
                        height: 112,
                        cacheHeight: 224,
                        errorBuilder: (_, _, _) => const Text('原题图片无法读取'),
                      ),
                    ),
                  );
                }
                return snapshot.connectionState == ConnectionState.done
                    ? const Text('原题图片无法读取')
                    : const LinearProgressIndicator();
              },
            ),
          if (_question.hint.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('题干 · 用户输入'),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: SelectableText(_question.hint),
                ),
              ],
            ),
          if (_question.summary.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(
                _question.snapped && !_question.offline ? '模型摘要' : '场景说明',
              ),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: SelectableText(_question.summary),
                ),
              ],
            ),
          Row(
            children: [
              const Expanded(child: Text('我的错因')),
              TextButton(
                onPressed: _deleting ? null : _editQuestion,
                child: const Text('编辑'),
              ),
            ],
          ),
          if (_question.note.isNotEmpty) SelectableText(_question.note),
          _experiment(original, original: true),
          const SizedBox(height: 12),
          Text(
            '我的实验 · ${attempts.length}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (final experiment in attempts) _experiment(experiment),
        ],
      ),
    );
  }

  Widget _experiment(NotebookExperiment item, {bool original = false}) {
    final changes = item.config.differences(_question.original);
    return ExpansionTile(
      key: ValueKey(item.id),
      tilePadding: EdgeInsets.zero,
      title: Text(item.name),
      subtitle: Text(
        original
            ? item.config.summary
            : changes.map((change) => change.text).join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: ManimColors.gold),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            onPressed: _deleting ? null : () => _replay(item),
            child: const Text('复现'),
          ),
          const Icon(Icons.expand_more),
        ],
      ),
      children: [
        if (original && item.name != '原始实验')
          const ListTile(dense: true, title: Text('原始实验')),
        for (final param in item.config.parameters.values)
          ListTile(
            dense: true,
            title: Text(param.label),
            trailing: Text(param.value),
          ),
        for (final change in changes)
          ListTile(
            dense: true,
            title: Text(change.label),
            trailing: Text(change.text),
          ),
        ListTile(
          dense: true,
          title: Text(
            '保存时间 · ${item.savedAt.toLocal().toString().split('.').first}',
          ),
        ),
        if (item.observation.isNotEmpty)
          ListTile(
            dense: true,
            title: const Text('本次观察'),
            subtitle: Text(item.observation),
          ),
        Wrap(
          children: [
            TextButton(
              onPressed: _deleting ? null : () => _editExperiment(item),
              child: const Text('编辑实验'),
            ),
            if (!original)
              TextButton(
                onPressed: _deleting ? null : () => _delete(item),
                child: const Text('删除实验'),
              ),
          ],
        ),
      ],
    );
  }
}
