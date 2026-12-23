import 'package:flutter/material.dart';
import 'planner.dart';

class CourseEditor extends StatefulWidget {
  final Planner draft;
  final Lesson lesson;
  final int tab;
  const CourseEditor(this.draft, this.lesson, {super.key, this.tab = 0});
  @override
  State<CourseEditor> createState() => _CourseEditorState();
}

class _CourseEditorState extends State<CourseEditor> {
  late final lesson = widget.lesson;
  late final p = widget.draft;
  late final name = TextEditingController(text: lesson.name),
      room = TextEditingController(text: lesson.room),
      period = TextEditingController(text: lesson.period);
  late DateTime start = lesson.start, end = lesson.end;
  String? error;
  int weeks = 1;
  @override
  void dispose() {
    name.dispose();
    room.dispose();
    period.dispose();
    super.dispose();
  }

  Future<void> changeTime(bool first) async {
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(first ? start : end),
    );
    if (time != null && mounted) {
      setState(() {
        final next = DateTime(
          start.year,
          start.month,
          start.day,
          time.hour,
          time.minute,
        );
        if (first) {
          start = next;
        } else {
          end = next;
        }
      });
    }
  }

  void save() {
    try {
      if (period.text.trim().isEmpty) throw const FormatException('请填写节次');
      p.schedule(
        Lesson(
          lesson.id,
          lesson.course,
          name.text.trim(),
          room.text.trim(),
          period.text.trim(),
          start,
          end,
        ),
        weeks,
      );
      Navigator.pop(context, p);
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  Future<void> assignment([Homework? existing]) async {
    String value = existing?.text ?? '';
    DateTime? due = existing?.due;
    final result = await showDialog<Homework>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(existing == null ? '记作业' : '修改作业'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: value,
                maxLines: 2,
                decoration: const InputDecoration(labelText: '作业内容'),
                onChanged: (s) => update(() => value = s),
              ),
              TextButton(
                onPressed: () async {
                  final picked = await pickDate(context, due ?? DateTime.now());
                  if (context.mounted && picked != null) {
                    update(() => due = picked);
                  }
                },
                child: Text(due == null ? '选择截止日期' : dayKey(due!)),
              ),
              if (due != null)
                TextButton(
                  onPressed: () => update(() => due = null),
                  child: const Text('清除日期'),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: value.trim().isEmpty
                  ? null
                  : () => Navigator.pop(
                      ctx,
                      Homework(
                        lesson.course,
                        value.trim(),
                        due,
                        existing?.done ?? false,
                      ),
                    ),
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
    if (result != null && mounted) {
      setState(() {
        p.homework.remove(existing);
        p.homework.add(result);
      });
    }
  }

  Future<void> event([Event? original]) async {
    String? method = original?.method, phase = original?.phase;
    final result = await showDialog<Event>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('点名记录'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('点名方式 · 必选'),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final m in methods)
                      ChoiceChip(
                        label: Text(m),
                        selected: method == m,
                        onSelected: (_) => update(() => method = m),
                      ),
                  ],
                ),
                const Text('点名时段 · 必选'),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final t in phases)
                      ChoiceChip(
                        label: Text(t),
                        selected: phase == t,
                        onSelected: (_) => update(() => phase = t),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: method == null || phase == null
                  ? null
                  : () => Navigator.pop(
                      ctx,
                      Event(method!, phase!, original?.remote),
                    ),
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
    if (result != null && mounted) {
      setState(() {
        final rows = p.calls[lesson.id] ??= [];
        if (original == null) {
          rows.add(result);
        } else {
          rows[rows.indexOf(original)] = result;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final events = p.calls[lesson.id], stats = p.stats(lesson.course);
    return DefaultTabController(
      length: 3,
      initialIndex: widget.tab,
      child: Scaffold(
        appBar: AppBar(
          title: Text(lesson.name.isEmpty ? '新增课程' : lesson.name),
          bottom: const TabBar(
            tabs: [
              Tab(text: '课程信息'),
              Tab(text: '作业'),
              Tab(text: '点名记录'),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                FilledButton(
                  onPressed: save,
                  child: const Center(child: Text('保存修改')),
                ),
              ],
            ),
          ),
        ),
        body: TabBarView(
          children: [
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                for (final pair in [
                  (name, '课程名称'),
                  (room, '上课地点'),
                  (period, '节次'),
                ])
                  TextField(
                    controller: pair.$1,
                    decoration: InputDecoration(labelText: pair.$2),
                  ),
                ListTile(
                  title: Text(
                    '${dayKey(start)} 周${"一二三四五六日"[start.weekday - 1]}',
                  ),
                  trailing: const Icon(Icons.calendar_today),
                  onTap: () async {
                    final d = await pickDate(context, start);
                    if (mounted && d != null) {
                      setState(() {
                        start = DateTime(
                          d.year,
                          d.month,
                          d.day,
                          start.hour,
                          start.minute,
                        );
                        end = DateTime(
                          d.year,
                          d.month,
                          d.day,
                          end.hour,
                          end.minute,
                        );
                      });
                    }
                  },
                ),
                Wrap(
                  children: [
                    TextButton(
                      onPressed: () => changeTime(true),
                      child: Text('上课 ${hhmm(start)}'),
                    ),
                    TextButton(
                      onPressed: () => changeTime(false),
                      child: Text('下课 ${hhmm(end)}'),
                    ),
                  ],
                ),
                if (!p.lessons.containsKey(lesson.id))
                  DropdownButtonFormField<int>(
                    initialValue: 1,
                    decoration: const InputDecoration(labelText: '每周重复（含本周）'),
                    items: [
                      for (int i = 1; i <= 24; i++)
                        DropdownMenuItem(
                          value: i,
                          child: Text(i == 1 ? '仅本次' : '连续 $i 周'),
                        ),
                    ],
                    onChanged: (n) => weeks = n ?? 1,
                  )
                else
                  const Text('仅修改本次课程，作业按课程共享。'),
              ],
            ),
            ListView(
              children: [
                TextButton(
                  onPressed: () => assignment(),
                  child: const Text('＋ 记作业'),
                ),
                for (final h in p.homework.where(
                  (h) => h.course == lesson.course,
                ))
                  ListTile(
                    leading: Checkbox(
                      value: h.done,
                      onChanged: (v) => setState(() => h.done = v!),
                    ),
                    title: Text(h.text),
                    subtitle: Text(h.due == null ? '无截止日期' : dayKey(h.due!)),
                    onTap: () => assignment(h),
                    trailing: IconButton(
                      tooltip: '删除',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => setState(() => p.homework.remove(h)),
                    ),
                  ),
              ],
            ),
            ListView(
              padding: const EdgeInsets.all(12),
              children: [
                Text(
                  stats.total == 0
                      ? '暂无点名统计'
                      : '点名率 ${(100 * stats.called / stats.total).round()}% · ${stats.called}/${stats.total} 堂课',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text('${dayKey(start)} · ${period.text}'),
                if (events == null || events.isEmpty)
                  TextButton(
                    onPressed: () => setState(() {
                      if (events == null) {
                        p.calls[lesson.id] = [];
                      } else {
                        p.calls.remove(lesson.id);
                      }
                    }),
                    child: Text(events == null ? '本堂课未点名' : '已记为未点名 · 撤销'),
                  ),
                if (events != null)
                  for (final e in events)
                    ListTile(
                      title: Text('${e.method} · ${e.phase}'),
                      subtitle: Text(e.remote == null ? '手动记录' : '自动记录'),
                      onTap: () => event(e),
                      trailing: IconButton(
                        tooltip: '移除',
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed: () => setState(() {
                          events.remove(e);
                          if (events.isEmpty) p.calls.remove(lesson.id);
                        }),
                      ),
                    ),
                FilledButton.tonal(
                  onPressed: () => event(),
                  child: Text(events?.isNotEmpty == true ? '再记一次点名' : '记录点名'),
                ),
                for (final l in p.lessons.values.where(
                  (l) =>
                      l.course == lesson.course &&
                      l.id != lesson.id &&
                      p.calls.containsKey(l.id),
                ))
                  ListTile(
                    title: Text('${dayKey(l.start)} · ${l.period}'),
                    subtitle: Text(
                      p.calls[l.id]!.isEmpty
                          ? '未点名'
                          : p.calls[l.id]!
                                .map((e) => '${e.method} · ${e.phase}')
                                .join('、'),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Future<DateTime?> pickDate(BuildContext context, DateTime date) =>
    showDatePicker(
      context: context,
      initialDate: date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
