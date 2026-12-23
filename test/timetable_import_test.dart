import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tronclass/campus/planner.dart';
import 'package:tronclass/campus/timetable_import.dart';
import 'package:tronclass/campus/timetable_import_page.dart';

Map<String, Object?> rawPeriod(
  int id,
  String start,
  String end, [
  String room = '致理楼L1-307',
]) {
  return {
    'id': id,
    'start_time': start,
    'end_time': end,
    'room': {'room_name': room},
  };
}

Lesson imported({
  String id = 'imp:1:101',
  String course = 'tc:1',
  String name = '线性代数',
  String room = '致理楼L1-307',
  String period = '7–9 节',
  DateTime? start,
  DateTime? end,
}) {
  return Lesson(
    id,
    course,
    name,
    room,
    period,
    start ?? DateTime(2026, 9, 29, 14, 15),
    end ?? DateTime(2026, 9, 29, 16, 40),
  );
}

void main() {
  test('课表解析把连续小节合并成完整课次并去重', () {
    final course = TimetableCourse.fromApi(
      {'id': 32306, 'name': '线性代数'},
      [
        rawPeriod(101, '2026-09-29T14:15:00', '2026-09-29T14:55:00'),
        rawPeriod(102, '2026-09-29T15:00:00', '2026-09-29T15:40:00'),
        rawPeriod(103, '2026-09-29T16:00:00', '2026-09-29T16:40:00'),
        // 接口重复下发同一小节时不重复计数
        rawPeriod(103, '2026-09-29T16:00:00', '2026-09-29T16:40:00'),
        // 间隔 140 分钟，是另一堂晚课
        rawPeriod(104, '2026-09-29T19:00:00', '2026-09-29T19:40:00'),
      ],
    );

    expect(course.periodCount, 4);
    expect(course.lessons, hasLength(2));
    final block = course.lessons.first;
    expect(block.id, 'imp:32306:101');
    expect(block.course, 'tc:32306');
    expect(block.name, '线性代数');
    expect(block.room, '致理楼L1-307');
    expect(block.period, '7–9 节');
    expect(block.start, DateTime(2026, 9, 29, 14, 15));
    expect(block.end, DateTime(2026, 9, 29, 16, 40));

    final evening = course.lessons.last;
    expect(evening.id, 'imp:32306:104');
    expect(evening.period, '11 节');
    expect(course.patterns.first.label, '周二 14:15–16:40 · 致理楼L1-307 · 1 次');
  });

  test('接口 UTC 时间按设备本地时区落地', () {
    final course = TimetableCourse.fromApi(
      {'id': 1, 'name': '测试课程'},
      [rawPeriod(1, '2026-09-29T06:15:00Z', '2026-09-29T06:55:00Z')],
    );
    final expected = DateTime.parse('2026-09-29T06:15:00Z').toLocal();
    expect(course.lessons.single.start, expected);
    expect(course.lessons.single.start.isUtc, isFalse);
  });

  test('默认导入保留手动课次并在重复导入时保持幂等', () {
    final manual = Lesson(
      'manual',
      'local:1',
      '高等数学',
      'A302',
      '1–2 节',
      DateTime(2026, 9, 29, 8, 30),
      DateTime(2026, 9, 29, 9, 55),
    );
    final base = Planner()
      ..put(manual)
      ..alerts = true
      ..homework.add(Homework('local:1', '作业', null))
      ..calls['manual'] = [Event('口头点名', '课前')];
    final incoming = [
      imported(),
      imported(
        id: 'imp:1:102',
        start: DateTime(2026, 9, 29, 8, 30),
        end: DateTime(2026, 9, 29, 9, 55),
      ),
    ];

    final first = mergeTimetable(base, incoming);
    expect(first.added, 1);
    expect(first.conflicts, 1);
    expect(first.planner.lessons['manual'], isNotNull);
    expect(first.planner.lessons['imp:1:101'], isNotNull);
    expect(first.planner.lessons['imp:1:102'], isNull);
    expect(first.planner.alerts, isTrue);
    expect(first.planner.homework.single.text, '作业');
    expect(first.planner.calls['manual'], hasLength(1));

    final again = mergeTimetable(first.planner, incoming);
    expect(again.added, 0);
    expect(again.unchanged, 1);
    expect(again.conflicts, 1);
    expect(again.planner.lessons, hasLength(2));
  });

  test('只有明确覆盖冲突时才替换现有课次', () {
    final manual = Lesson(
      'manual',
      'local:1',
      '高等数学',
      'A302',
      '1–2 节',
      DateTime(2026, 9, 29, 8, 30),
      DateTime(2026, 9, 29, 9, 55),
    );
    final base = Planner()..put(manual);
    final incoming = [
      imported(),
      imported(
        id: 'imp:1:102',
        start: DateTime(2026, 9, 29, 8, 30),
        end: DateTime(2026, 9, 29, 9, 55),
      ),
    ];

    final result = mergeTimetable(base, incoming, replaceConflicts: true);
    expect(result.added, 2);
    expect(result.replaced, 1);
    expect(result.planner.lessons['manual'], isNull);
    expect(result.planner.lessons['imp:1:102'], isNotNull);
  });

  test('同一课次在本地改过后始终保留本地版本', () {
    final localEdit = imported(name: '我改过的线性代数');
    final base = Planner()..put(localEdit);
    final incoming = [imported()];

    for (final overwrite in [false, true]) {
      final result = mergeTimetable(
        base,
        incoming,
        replaceConflicts: overwrite,
      );
      expect(result.added, 0);
      expect(result.keptLocal, 1);
      expect(result.planner.lessons['imp:1:101']!.name, '我改过的线性代数');
    }
  });

  testWidgets('导入页可预览冲突并选择覆盖导入', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final manual = Lesson(
      'manual',
      'local:1',
      '高等数学',
      'A302',
      '1–2 节',
      DateTime(2026, 9, 29, 14, 15),
      DateTime(2026, 9, 29, 15, 40),
    );
    final base = Planner()..put(manual);
    final course = TimetableCourse(
      id: 1,
      name: '线性代数',
      lessons: [imported()],
      periodCount: 3,
    );
    TimetableMergeResult? outcome;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  outcome = await Navigator.of(context)
                      .push<TimetableMergeResult>(
                        MaterialPageRoute(
                          builder: (_) => TimetableImportPage(
                            plan: base,
                            load: () async => TimetableImportData(
                              courses: [course],
                              failed: 0,
                            ),
                          ),
                        ),
                      );
                },
                child: const Text('打开导入页'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开导入页'));
    await tester.pumpAndSettle();
    expect(find.text('线性代数'), findsOneWidget);
    expect(find.text('已选 1/1 门 · 1 个课次'), findsOneWidget);

    await tester.tap(find.text('预览并导入'));
    await tester.pumpAndSettle();
    expect(find.text('导入预览'), findsOneWidget);
    expect(find.text('发现 1 个时间冲突'), findsOneWidget);
    expect(find.text('覆盖冲突并导入'), findsOneWidget);

    await tester.tap(find.text('覆盖冲突并导入'));
    await tester.pumpAndSettle();
    expect(outcome, isNotNull);
    expect(outcome!.added, 1);
    expect(outcome!.replaced, 1);
    expect(outcome!.planner.lessons['imp:1:101'], isNotNull);
    expect(outcome!.planner.lessons['manual'], isNull);
  });
}
