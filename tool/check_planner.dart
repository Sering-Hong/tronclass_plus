import 'dart:io';
import 'package:tronclass/campus/planner.dart';

int passed = 0;
void check(bool ok, String label) {
  if (!ok) throw StateError(label);
  passed++;
}

void invalid(void Function() action, String label) {
  try {
    action();
  } on FormatException {
    passed++;
    return;
  }
  throw StateError(label);
}

void main() {
  final p = Planner();
  DateTime at(int minute) => DateTime(2026, 12, 22, 8, minute);
  Lesson slot(String id, int start, int end) =>
      Lesson(id, 'tc:7', '数学', 'B', '1-2', at(start), at(end));
  final l = slot('a', 0, 100);
  p.put(l);
  for (final pair in {
    -16: null,
    -15: '课前',
    -1: '课前',
    0: '上课中途',
    89: '上课中途',
    90: '下课前',
    100: null,
  }.entries) {
    check(l.phase(at(pair.key)) == pair.value, 'boundary ${pair.key}');
  }
  invalid(() => p.put(slot('b', 50, 120)), 'conflict');
  invalid(() => slot('b', 100, 50), 'reversed');
  invalid(() => Event('', '课前'), 'missing method');
  invalid(() => Event('口头点名', ''), 'missing phase');
  invalid(() => Homework('x', ' ', null), 'empty text');
  check(p.stats('tc:7').total == 0, 'unrecorded');
  check(!p.capture(3, 8, '雷达点名', at(5)), 'wrong course');
  check(!p.capture(3, 7, null, at(5)), 'unknown kind');
  check(!p.capture(3, 7, '数字点名', null), 'no time');
  check(p.capture(3, 7, '雷达点名', at(5)), 'automatic');
  check(!p.capture(3, 7, '雷达点名', at(5)), 'duplicate');
  check(p.capture(4, 7, '数字点名', at(95)), 'second call');
  check(p.stats('tc:7') == (called: 1, total: 1), 'one class');
  p.put(slot('b', 100, 200));
  check(!p.capture(5, 7, '数字点名', at(96)), 'ambiguous');
  p.calls['b'] = [];
  check(p.stats('tc:7') == (called: 1, total: 2), 'no roll call');
  p.calls['a']!.removeAt(0);
  p.homework.add(Homework('tc:7', '阅读', at(50), true));
  final restored = Planner.read(p.encode());
  check(
    restored.homework.single.done && restored.encode() == p.encode(),
    'round trip',
  );
  check(!restored.capture(3, 7, '雷达点名', at(5)), 'deleted stays deleted');
  check(accountKey('a', 'b:c') != accountKey('a:b', 'c'), 'different accounts');
  check(statusLabel('???') == '状态未知', 'unknown status');
  check(
    kind(false, false, 'unknown') == null && kind(true, true, 'qr') == null,
    'unknown type',
  );
  invalid(() => Planner.read('{"version":2}'), 'schema');
  final batch = Planner();
  final first = Lesson('local', 'math', '数学', 'A', '1–2', at(0), at(100));
  batch.schedule(first, 3);
  check(batch.lessons.length == 3, 'weekly');
  batch.homework.add(Homework('math', '作业', null));
  batch.linkCourse('math', 91);
  check(batch.homework.single.course == 'tc:91', 'keep homework');
  check(
    batch.capture(90, 91, '数字点名', at(1).add(const Duration(days: 7))),
    'linked occurrence',
  );
  final before = batch.encode();
  invalid(
    () => batch.schedule(
      Lesson(
        'x',
        'x',
        '物理',
        'B',
        '1',
        at(0).subtract(const Duration(days: 7)),
        at(90).subtract(const Duration(days: 7)),
      ),
      4,
    ),
    'later conflict',
  );
  check(before == batch.encode(), 'atomic repeat');
  check(!batch.shouldNotify(1, 'pending'), 'opt in');
  batch.alerts = true;
  check(batch.shouldNotify(1, 'pending'), 'new alert');
  check(!batch.shouldNotify(2, 'present'), 'skip attended');
  check(
    !Planner.read(batch.encode()).shouldNotify(1, 'pending'),
    'notification after restart',
  );
  stdout.writeln('PASS $passed');
}
