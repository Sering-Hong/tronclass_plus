import 'package:flutter/material.dart';
import 'planner.dart';

class WeekGrid extends StatelessWidget {
  final List<Lesson> lessons;
  final DateTime monday;
  final bool weekends;
  final ValueChanged<Lesson> open;
  final ValueChanged<DateTime> select;
  final void Function(DateTime, Lesson?) create;
  const WeekGrid({
    super.key,
    required this.lessons,
    required this.monday,
    required this.weekends,
    required this.open,
    required this.select,
    required this.create,
  });

  @override
  Widget build(BuildContext context) {
    final days = List.generate(
      weekends ? 7 : 5,
      (i) => monday.add(Duration(days: i)),
    );
    final byTime = <String, Map<int, Lesson>>{};
    for (final l in lessons) {
      if (l.start.isBefore(monday) ||
          !l.start.isBefore(monday.add(Duration(days: days.length)))) {
        continue;
      }
      (byTime[hhmm(l.start)] ??= {})[l.start.weekday] = l;
    }
    final starts = byTime.keys.toList()..sort();
    final colors = Theme.of(context).colorScheme;
    Widget cell(DateTime d, Lesson? l, Lesson? sample) {
      final tint = l == null
          ? colors.surfaceContainerLow
          : Color.alphaBlend(
              Colors.primaries[l.course.hashCode % Colors.primaries.length]
                  .withValues(alpha: .2),
              colors.surface,
            );
      return Padding(
        padding: const EdgeInsets.all(2),
        child: Material(
          color: tint,
          borderRadius: BorderRadius.circular(9),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => l == null ? create(d, sample) : open(l),
            child: Container(
              constraints: const BoxConstraints(minHeight: 82),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
              child: l == null
                  ? Icon(
                      Icons.add,
                      size: 17,
                      color: colors.outline,
                      semanticLabel: '添加课次',
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          l.name,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        if (l.room.isNotEmpty)
                          Text(
                            l.room,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 12),
                          ),
                        Text(
                          l.period,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 11),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, c) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: c.maxWidth.clamp(46.0 + days.length * 49, double.infinity),
          child: Table(
            columnWidths: const {0: FixedColumnWidth(46)},
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            children: [
              TableRow(
                children: [
                  const Text('时间', style: TextStyle(fontSize: 12)),
                  for (final d in days)
                    InkWell(
                      onTap: () => select(d),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text(
                          '周${"一二三四五六日"[d.weekday - 1]}\n${d.day}',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: DateUtils.isSameDay(DateTime.now(), d)
                                ? colors.primary
                                : colors.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              for (final time in starts)
                TableRow(
                  children: [
                    Text(time, style: const TextStyle(fontSize: 12)),
                    for (final d in days)
                      cell(
                        d,
                        byTime[time]![d.weekday],
                        byTime[time]!.values.first,
                      ),
                  ],
                ),
              TableRow(
                children: [
                  const Text('新增', style: TextStyle(fontSize: 12)),
                  for (final d in days) cell(d, null, null),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
