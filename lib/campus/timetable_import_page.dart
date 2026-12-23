import 'package:flutter/material.dart';
import 'planner.dart';
import 'timetable_import.dart';

class TimetableImportPage extends StatefulWidget {
  final Planner plan;
  final Future<TimetableImportData> Function() load;
  const TimetableImportPage({
    super.key,
    required this.plan,
    required this.load,
  });

  @override
  State<TimetableImportPage> createState() => _TimetableImportPageState();
}

class _TimetableImportPageState extends State<TimetableImportPage> {
  bool loading = true;
  String? error;
  TimetableImportData? data;
  final selected = <int>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result = await widget.load();
      if (!mounted) return;
      setState(() {
        data = result;
        selected
          ..clear()
          ..addAll(result.courses.map((course) => course.id));
        loading = false;
      });
    } catch (value) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = value is TimetableImportException
            ? value.message
            : '读取课表失败，请检查网络后重试';
      });
    }
  }

  List<Lesson> get _selectedLessons => [
    for (final course in data?.courses ?? const <TimetableCourse>[])
      if (selected.contains(course.id)) ...course.lessons,
  ];

  void _toggle(int id) {
    setState(() {
      if (!selected.remove(id)) selected.add(id);
    });
  }

  Future<void> _showPreview() async {
    final chosen = _selectedLessons;
    if (chosen.isEmpty) return;
    final preview = mergeTimetable(widget.plan, chosen);
    final overwrite = preview.conflicts > 0
        ? mergeTimetable(widget.plan, chosen, replaceConflicts: true)
        : null;
    if (!mounted) return;

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final colors = Theme.of(ctx).colorScheme;
        return AlertDialog(
          title: const Text('导入预览'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (preview.added > 0)
                  _previewLine(
                    ctx,
                    Icons.add_circle_outline,
                    '新增 ${preview.added} 个课次',
                  ),
                if (preview.unchanged > 0)
                  _previewLine(
                    ctx,
                    Icons.check_circle_outline,
                    '已有 ${preview.unchanged} 个课次，不重复添加',
                  ),
                if (preview.keptLocal > 0)
                  _previewLine(
                    ctx,
                    Icons.edit_outlined,
                    '保留 ${preview.keptLocal} 个本地修改的课次',
                  ),
                if (preview.conflicts > 0) ...[
                  _previewLine(
                    ctx,
                    Icons.warning_amber_rounded,
                    '发现 ${preview.conflicts} 个时间冲突',
                    color: colors.error,
                  ),
                  const SizedBox(height: 6),
                  const Text('冲突课次默认跳过，现有课表不会被改动。也可以选择覆盖冲突。'),
                ],
                if (preview.added == 0 && preview.conflicts == 0)
                  _previewLine(
                    ctx,
                    Icons.info_outline,
                    preview.keptLocal > 0 ? '没有新增课次，本地修改已保留' : '这些课次都已经在课表中',
                  ),
              ],
            ),
          ),
          actions: [
            if (preview.added > 0 || preview.conflicts > 0)
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
            if (overwrite != null)
              preview.added == 0
                  ? FilledButton(
                      onPressed: () => Navigator.pop(ctx, 'overwrite'),
                      child: const Text('覆盖冲突并导入'),
                    )
                  : TextButton(
                      onPressed: () => Navigator.pop(ctx, 'overwrite'),
                      child: const Text('覆盖冲突并导入'),
                    ),
            if (preview.added > 0)
              FilledButton(
                onPressed: () => Navigator.pop(ctx, 'keep'),
                child: Text(preview.conflicts > 0 ? '保留本地并导入' : '导入'),
              ),
            if (preview.added == 0 && preview.conflicts == 0)
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('知道了'),
              ),
          ],
        );
      },
    );
    if (!mounted) return;
    if (choice == 'keep') Navigator.of(context).pop(preview);
    if (choice == 'overwrite' && overwrite != null) {
      Navigator.of(context).pop(overwrite);
    }
  }

  Widget _previewLine(
    BuildContext context,
    IconData icon,
    String text, {
    Color? color,
  }) {
    final tint = color ?? Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 19, color: tint),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(color: color)),
          ),
        ],
      ),
    );
  }

  String _md(DateTime date) => '${date.month}/${date.day}';

  Widget _courseCard(TimetableCourse course) {
    final patterns = course.patterns;
    final hint = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      height: 1.35,
    );
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: CheckboxListTile(
        value: selected.contains(course.id),
        onChanged: (_) => _toggle(course.id),
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: const EdgeInsets.fromLTRB(4, 6, 12, 6),
        title: Text(
          course.name,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 2),
            Text(
              '${course.lessons.length} 个课次（${course.periodCount} 小节）'
              ' · ${_md(course.firstStart)}–${_md(course.lastStart)}',
              style: hint,
            ),
            for (final pattern in patterns.take(4))
              Text(pattern.label, style: hint),
            if (patterns.length > 4)
              Text('另有 ${patterns.length - 4} 种上课时间', style: hint),
          ],
        ),
      ),
    );
  }

  Widget _content() {
    if (loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 14),
            Text('正在读取畅课课表…'),
          ],
        ),
      );
    }
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_outlined,
                size: 42,
                color: Theme.of(context).colorScheme.outline,
              ),
              const SizedBox(height: 12),
              Text(error!, textAlign: TextAlign.center),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('重新读取'),
              ),
            ],
          ),
        ),
      );
    }
    final result = data!;
    if (result.courses.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.event_busy_outlined,
                size: 42,
                color: Theme.of(context).colorScheme.outline,
              ),
              const SizedBox(height: 12),
              const Text(
                '当前账号没有可导入的排课',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                result.failed > 0
                    ? '有 ${result.failed} 门课程读取失败，可以稍后重试。'
                    : '学校课程里暂时没有包含上课时间的课次。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('重新读取'),
              ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
      children: [
        Text(
          '从当前登录的畅课账号读取排课；同一课程的连续小节会合并成一堂完整课。',
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        if (result.failed > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '有 ${result.failed} 门课程读取失败，已跳过。',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 10),
        Text(
          '共 ${result.courses.length} 门有排课的课程 · ${result.lessonCount} 个课次',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        for (final course in result.courses) _courseCard(course),
        const SizedBox(height: 8),
        Text(
          '导入前的预览不会改动现有课表。已导入的课次不会重复添加；同一编号在本地改过的课次默认保留。',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final courses = data?.courses ?? const <TimetableCourse>[];
    final selectedLessons = _selectedLessons;
    return Scaffold(
      appBar: AppBar(
        title: const Text('导入课表'),
        actions: [
          IconButton(
            onPressed: loading ? null : _load,
            tooltip: '重新读取',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _content(),
      bottomNavigationBar: loading || error != null || courses.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '已选 ${selected.length}/${courses.length} 门 · '
                            '${selectedLessons.length} 个课次',
                          ),
                        ),
                        TextButton(
                          onPressed: selected.length == courses.length
                              ? () => setState(selected.clear)
                              : () => setState(
                                  () => selected.addAll(
                                    courses.map((course) => course.id),
                                  ),
                                ),
                          child: Text(
                            selected.length == courses.length ? '清空' : '全选',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: selectedLessons.isEmpty
                            ? null
                            : _showPreview,
                        icon: const Icon(Icons.preview_outlined),
                        label: const Text('预览并导入'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
