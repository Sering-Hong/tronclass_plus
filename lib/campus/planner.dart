import 'dart:convert';

const methods = ['口头点名', '雷达点名', '纯定位', '蓝牙＋定位', '数字点名', '二维码', '其他'];
const phases = ['课前', '上课中途', '下课前'];

String dayKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';
String hhmm(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:'
    '${d.minute.toString().padLeft(2, '0')}';
String accountKey(String school, String user) =>
    'campus.v1.${jsonEncode([school, user])}';

class Lesson {
  final String id, course, name, room, period;
  final DateTime start, end;
  Lesson(
    this.id,
    this.course,
    this.name,
    this.room,
    this.period,
    this.start,
    this.end,
  ) {
    if (id.isEmpty ||
        course.isEmpty ||
        name.trim().isEmpty ||
        !end.isAfter(start) ||
        dayKey(start) != dayKey(end)) {
      throw const FormatException('请检查课程、日期和起止时间');
    }
  }
  String? phase(DateTime at) {
    if (at.isBefore(start.subtract(const Duration(minutes: 15))) ||
        !at.isBefore(end)) {
      return null;
    }
    if (at.isBefore(start)) return phases.first;
    return at.isBefore(end.subtract(const Duration(minutes: 10)))
        ? phases[1]
        : phases.last;
  }

  List<String> toJson() => [
    id,
    course,
    name,
    room,
    period,
    start.toIso8601String(),
    end.toIso8601String(),
  ];
  factory Lesson.read(List a) => Lesson(
    a[0],
    a[1],
    a[2],
    a[3],
    a[4],
    DateTime.parse(a[5]),
    DateTime.parse(a[6]),
  );
}

class Event {
  final String method, phase;
  final int? remote;
  Event(this.method, this.phase, [this.remote]) {
    if (!methods.contains(method) || !phases.contains(phase)) {
      throw const FormatException('请选择方式和时段');
    }
  }
  List<Object?> toJson() => [method, phase, remote];
}

class Homework {
  final String course, text;
  final DateTime? due;
  bool done;
  Homework(this.course, this.text, this.due, [this.done = false]) {
    if (text.trim().isEmpty) throw const FormatException('请填写作业');
  }
  List<Object?> toJson() => [course, text, due?.toIso8601String(), done];
}

class Planner {
  final lessons = <String, Lesson>{};
  final homework = <Homework>[];
  // Absent key = unknown. Empty list = explicitly no roll call.
  final calls = <String, List<Event>>{};
  final seen = <int>{};
  final notified = <int>{};
  bool alerts = false;
  static const int _maxTrackedIds = 500;

  bool _boundedAdd(Set<int> set, int id) {
    final added = set.add(id);
    while (set.length > _maxTrackedIds) {
      set.remove(set.first);
    }
    return added;
  }

  bool shouldNotify(int id, String status) {
    if (!alerts ||
        id <= 0 ||
        [
          'on_call',
          'on_call_fine',
          'present',
          'excused',
          'late',
        ].contains(status)) {
      return false;
    }
    return _boundedAdd(notified, id);
  }

  void put(Lesson item) {
    for (final old in lessons.values) {
      if (old.id != item.id &&
          old.start.isBefore(item.end) &&
          item.start.isBefore(old.end)) {
        throw FormatException('与「${old.name}」时间冲突');
      }
    }
    lessons[item.id] = item;
  }

  ({int called, int total}) stats(String course) {
    final rows = lessons.values
        .where((l) => l.course == course && calls.containsKey(l.id))
        .map((l) => calls[l.id]!);
    return (called: rows.where((e) => e.isNotEmpty).length, total: rows.length);
  }

  bool capture(int task, int course, String? method, DateTime? at) {
    if (task <= 0 ||
        course <= 0 ||
        at == null ||
        method == null ||
        seen.contains(task)) {
      return false;
    }
    final matches = lessons.values
        .where((l) => l.course == 'tc:$course' && l.phase(at) != null)
        .toList();
    if (matches.length != 1) return false;
    final l = matches.single;
    final event = Event(method, l.phase(at)!, task);
    (calls[l.id] ??= []).add(event);
    _boundedAdd(seen, task);
    return true;
  }

  // Validate every occurrence before changing any lesson.
  void schedule(Lesson first, int count) {
    if (count < 1 || count > 24) throw const FormatException('周数应为 1 至 24');
    final temp = Planner()..lessons.addAll(lessons);
    temp.put(first);
    for (var i = 1; i < count; i++) {
      final id = '${first.id}/$i';
      if (temp.lessons.containsKey(id)) throw const FormatException('课次已经存在');
      final step = Duration(days: 7 * i);
      temp.put(
        Lesson(
          id,
          first.course,
          first.name,
          first.room,
          first.period,
          first.start.add(step),
          first.end.add(step),
        ),
      );
    }
    lessons.addAll(temp.lessons);
  }

  void linkCourse(String local, int remote) {
    if (remote <= 0 ||
        local.startsWith('tc:') ||
        !lessons.values.any((l) => l.course == local)) {
      throw const FormatException('无法关联课程');
    }
    final target = 'tc:$remote';
    for (final l in lessons.values.where((l) => l.course == local).toList()) {
      lessons[l.id] = Lesson(
        l.id,
        target,
        l.name,
        l.room,
        l.period,
        l.start,
        l.end,
      );
    }
    for (var i = 0; i < homework.length; i++) {
      final h = homework[i];
      if (h.course == local) {
        homework[i] = Homework(target, h.text, h.due, h.done);
      }
    }
  }

  String encode() => jsonEncode({
    'version': 1,
    'lessons': lessons.values.toList(),
    'homework': homework,
    'calls': calls,
    'seen': seen.toList(),
    'notified': notified.toList(),
    'alerts': alerts,
  });
  Planner();
  factory Planner.read(String? raw) {
    final p = Planner();
    if (raw == null) return p;
    final m = jsonDecode(raw) as Map;
    if (m['version'] != 1) throw const FormatException('未知版本');
    for (final a in m['lessons']) {
      p.put(Lesson.read(a));
    }
    for (final a in m['homework']) {
      p.homework.add(
        Homework(a[0], a[1], a[2] == null ? null : DateTime.parse(a[2]), a[3]),
      );
    }
    (m['calls'] as Map).forEach((k, v) {
      p.calls[k] = [for (final a in v) Event(a[0], a[1], a[2])];
    });
    for (final id in (m['seen'] as List).cast<int>()) {
      p._boundedAdd(p.seen, id);
    }
    for (final id in (m['notified'] as List? ?? []).cast<int>()) {
      p._boundedAdd(p.notified, id);
    }
    p.alerts = m['alerts'];
    return p;
  }
}

String? kind(bool radar, bool number, String source) {
  if (radar && number) return null;
  if (radar) return '雷达点名';
  if (number) return '数字点名';
  return source == 'qr' ? '二维码' : null;
}

String statusLabel(String status) =>
    const {
      'on_call_fine': '已签到',
      'on_call': '已签到',
      'present': '出席',
      'late': '迟到',
      'excused': '请假',
      'absent': '缺席',
      'pending': '待签到',
    }[status] ??
    '状态未知';
