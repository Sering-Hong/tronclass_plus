import 'package:tronclass/campus/planner.dart';
import 'package:tronclass/data/model/tron_class/rollcalls_response/rollcalls_response.dart';

/// 一条签到提醒在系统通知栏里的任务卡内容。
///
/// 文案模板固定在这里，避免通知栏、应用内提示和测试各自拼一套不同的字。
class RollcallReminderCard {
  final int id;
  final String title;
  final String body;
  final String card;
  final String actionLabel;

  const RollcallReminderCard({
    required this.id,
    required this.title,
    required this.body,
    required this.card,
    required this.actionLabel,
  });

  factory RollcallReminderCard.fromTask(Rollcalls task, {String? method}) {
    final course = task.courseTitle.trim().isEmpty
        ? '新的点名'
        : task.courseTitle.trim();
    final how = method == null || method.trim().isEmpty ? '点名' : method.trim();
    final teacher = task.createdByName.trim().isEmpty
        ? '老师未知'
        : task.createdByName.trim();
    final at = DateTime.tryParse(task.rollcallTime)?.toLocal();
    final time = at == null ? '刚刚' : '${_two(at.hour)}:${_two(at.minute)}';
    return RollcallReminderCard(
      id: task.rollcallId,
      title: '签到提醒 · $course',
      body: '$how · $teacher',
      card:
          '课程：$course\n'
          '点名方式：$how\n'
          '发起老师：$teacher\n'
          '发起时间：$time\n'
          '点击卡片或「查看签到」打开签到页，及时确认。',
      actionLabel: '查看签到',
    );
  }

  Map<String, Object> toChannelArgs() => {
    'id': id,
    'title': title,
    'body': body,
    'card': card,
    'action': actionLabel,
  };
}

String _two(int value) => value.toString().padLeft(2, '0');

/// 自适应签到提醒轮询策略：
/// - 课表中有课程正在进行或处于前后 15 分钟缓冲窗口内时，按 25 秒高频检查；
/// - 非上课窗口放宽至 105 秒，减少耗电与服务器请求压力。
class ReminderPollingPolicy {
  ReminderPollingPolicy._();

  static const Duration classWindowBuffer = Duration(minutes: 15);
  static const Duration activeClassInterval = Duration(seconds: 25);
  static const Duration idleInterval = Duration(seconds: 105);

  /// 判断 [now] 是否落在课表任一课程的「课前 15 分钟 ~ 课后 15 分钟」窗口内。
  static bool isInClassWindow(Planner planner, DateTime now) {
    for (final lesson in planner.lessons.values) {
      final windowStart = lesson.start.subtract(classWindowBuffer);
      final windowEnd = lesson.end.add(classWindowBuffer);
      if (!now.isBefore(windowStart) && !now.isAfter(windowEnd)) {
        return true;
      }
    }
    return false;
  }

  /// 返回下一次轮询应等待的时间间隔。
  static Duration nextInterval(Planner planner, DateTime now) {
    return isInClassWindow(planner, now) ? activeClassInterval : idleInterval;
  }
}

/// 解析来自原生通知通道的打开载荷：
/// - `false` / `null` -> 不打开（`shouldOpen = false`）
/// - `true` -> 打开签到页（无指定 rollcallId）
/// - 正整数 `id` 或 `{'rollcallId': id}` -> 打开签到页并尝试直达对应点名任务
({bool shouldOpen, int? rollcallId}) parseReminderOpenPayload(dynamic raw) {
  if (raw == null || raw == false) {
    return (shouldOpen: false, rollcallId: null);
  }
  if (raw == true) {
    return (shouldOpen: true, rollcallId: null);
  }
  if (raw is int) {
    return (shouldOpen: true, rollcallId: raw > 0 ? raw : null);
  }
  if (raw is Map) {
    final idVal = raw['rollcallId'] ?? raw['id'];
    final id = idVal is int
        ? idVal
        : (idVal is num ? idVal.toInt() : int.tryParse('$idVal'));
    return (shouldOpen: true, rollcallId: (id != null && id > 0) ? id : null);
  }
  return (shouldOpen: false, rollcallId: null);
}
