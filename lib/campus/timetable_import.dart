import 'dart:async';

import 'package:dio/dio.dart';
import '../data/org_store.dart';
import 'planner.dart';

const _mergeGap = Duration(minutes: 20);

/// 深圳大学上课时间表。接口返回的是每个 40 分钟的小节，导入时先按
/// 同一课程、同一天、相邻不超过 20 分钟合并成一堂完整的课。
const _periods = [
  ('08:30', '09:10'),
  ('09:15', '09:55'),
  ('10:15', '10:55'),
  ('11:00', '11:40'),
  ('11:45', '12:25'),
  ('13:30', '14:10'),
  ('14:15', '14:55'),
  ('15:00', '15:40'),
  ('16:00', '16:40'),
  ('16:45', '17:25'),
  ('19:00', '19:40'),
  ('19:41', '20:20'),
  ('20:30', '21:10'),
  ('21:15', '21:55'),
];

class TimetableImportException implements Exception {
  final String message;
  const TimetableImportException(this.message);
  @override
  String toString() => message;
}

class TimetablePattern {
  final int weekday;
  final String start, end, room;
  final int count;
  const TimetablePattern({
    required this.weekday,
    required this.start,
    required this.end,
    required this.room,
    required this.count,
  });

  String get label =>
      '周${'一二三四五六日'[weekday - 1]} $start–$end'
      '${room.isEmpty ? '' : ' · $room'} · $count 次';
}

class TimetableCourse {
  final int id;
  final String name;
  final List<Lesson> lessons;
  final int periodCount;
  const TimetableCourse({
    required this.id,
    required this.name,
    required this.lessons,
    required this.periodCount,
  });

  DateTime get firstStart => lessons.first.start;
  DateTime get lastStart => lessons.last.start;

  List<String> get rooms {
    return {
      for (final lesson in lessons)
        if (lesson.room.isNotEmpty) lesson.room,
    }.toList();
  }

  List<TimetablePattern> get patterns {
    final grouped = <String, TimetablePattern>{};
    for (final lesson in lessons) {
      final start = hhmm(lesson.start), end = hhmm(lesson.end);
      final key = '${lesson.start.weekday}|$start|$end|${lesson.room}';
      final old = grouped[key];
      grouped[key] = TimetablePattern(
        weekday: lesson.start.weekday,
        start: start,
        end: end,
        room: lesson.room,
        count: (old?.count ?? 0) + 1,
      );
    }
    final rows = grouped.values.toList()
      ..sort((a, b) {
        var order = a.weekday.compareTo(b.weekday);
        if (order != 0) return order;
        order = a.start.compareTo(b.start);
        if (order != 0) return order;
        order = a.end.compareTo(b.end);
        if (order != 0) return order;
        return a.room.compareTo(b.room);
      });
    return rows;
  }

  factory TimetableCourse.fromApi(
    Map<dynamic, dynamic> course,
    List<dynamic> timetables,
  ) {
    final id = _asInt(course['id']);
    final name = '${course['name'] ?? ''}'.trim();
    if (id == null || id <= 0 || name.isEmpty) {
      throw const FormatException('课程信息不完整');
    }

    final seenIds = <int>{};
    final seenTimes = <String>{};
    final raw = <_RawPeriod>[];
    for (final item in timetables) {
      if (item is! Map) continue;
      final remoteId = _asInt(item['id']);
      final start = _time(item['start_time']);
      final end = _time(item['end_time']);
      if (start == null || end == null || !end.isAfter(start)) continue;
      if (dayKey(start) != dayKey(end)) continue;
      if (remoteId != null && !seenIds.add(remoteId)) continue;
      final room = _roomName(item['room']);
      final stamp =
          '${start.toUtc().microsecondsSinceEpoch}|'
          '${end.toUtc().microsecondsSinceEpoch}|$room';
      if (!seenTimes.add(stamp)) continue;
      raw.add(_RawPeriod(remoteId, start, end, room));
    }
    raw.sort((a, b) {
      final order = a.start.compareTo(b.start);
      return order != 0 ? order : a.end.compareTo(b.end);
    });

    final blocks = <_LessonBlock>[];
    for (final period in raw) {
      final last = blocks.isEmpty ? null : blocks.last;
      final canJoin =
          last != null &&
          dayKey(last.start) == dayKey(period.start) &&
          !period.start.isAfter(last.end.add(_mergeGap));
      if (canJoin) {
        if (period.end.isAfter(last.end)) last.end = period.end;
        last.periods++;
        if (period.room.isNotEmpty) last.rooms.add(period.room);
      } else {
        blocks.add(
          _LessonBlock(
            firstId: period.remoteId,
            start: period.start,
            end: period.end,
            room: period.room,
          ),
        );
      }
    }

    final lessons = <Lesson>[];
    for (final block in blocks) {
      final token = block.firstId ?? block.start.toUtc().microsecondsSinceEpoch;
      lessons.add(
        Lesson(
          'imp:$id:$token',
          'tc:$id',
          name,
          block.rooms.join(' / '),
          _periodLabel(block.start, block.end, block.periods),
          block.start,
          block.end,
        ),
      );
    }
    lessons.sort((a, b) => a.start.compareTo(b.start));
    return TimetableCourse(
      id: id,
      name: name,
      lessons: List.unmodifiable(lessons),
      periodCount: raw.length,
    );
  }
}

class TimetableImportData {
  final List<TimetableCourse> courses;
  final int failed;
  const TimetableImportData({required this.courses, required this.failed});

  int get lessonCount =>
      courses.fold(0, (total, course) => total + course.lessons.length);
}

class TimetableImporter {
  static const _requestTimeout = Duration(seconds: 20);

  /// 读取当前学校账号下的全部课程，再逐门取课表。单门失败会跳过，
  /// 不会因为一门课的接口异常丢掉其余课程；全部失败才中断。
  static Future<TimetableImportData> fetch(Dio dio) async {
    final apiUrl = AppOrg.current.apiUrl;
    Response<dynamic> response;
    try {
      response = await dio
          .get<dynamic>(
            '$apiUrl/api/my-courses',
            options: Options(responseType: ResponseType.json),
          )
          .timeout(_requestTimeout);
    } on TimeoutException {
      throw const TimetableImportException('连接超时，请检查网络后重试');
    } on DioException catch (error) {
      throw TimetableImportException(_networkMessage(error));
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const TimetableImportException('登录已失效，请重新登录');
    }
    final body = response.data;
    if (response.statusCode != 200 || body is! Map) {
      throw TimetableImportException(
        '读取课程失败（HTTP ${response.statusCode ?? "未知"}）',
      );
    }
    final rawCourses = body['courses'];
    final courses = <Map<String, dynamic>>[];
    if (rawCourses is List) {
      for (final item in rawCourses) {
        if (item is Map) courses.add(Map<String, dynamic>.from(item));
      }
    }
    if (courses.isEmpty) {
      return const TimetableImportData(courses: [], failed: 0);
    }

    final results = List<TimetableCourse?>.filled(courses.length, null);
    var next = 0, failed = 0;
    var unauthorized = false;

    Future<void> worker() async {
      while (!unauthorized) {
        final index = next++;
        if (index >= courses.length) return;
        final course = courses[index];
        final id = _asInt(course['id']);
        if (id == null || id <= 0) {
          failed++;
          continue;
        }
        try {
          final result = await dio
              .get<dynamic>(
                '$apiUrl/api/courses/$id/lesson-timetable',
                options: Options(responseType: ResponseType.json),
              )
              .timeout(_requestTimeout);
          if (result.statusCode == 401 || result.statusCode == 403) {
            unauthorized = true;
            return;
          }
          final data = result.data;
          if (result.statusCode != 200 ||
              data is! Map ||
              data['timetables'] is! List) {
            failed++;
            continue;
          }
          final timetable = TimetableCourse.fromApi(
            course,
            data['timetables'] as List,
          );
          if (timetable.lessons.isNotEmpty) results[index] = timetable;
        } on TimeoutException {
          failed++;
        } on DioException {
          failed++;
        } on FormatException {
          failed++;
        }
      }
    }

    final workerCount = courses.length < 4 ? courses.length : 4;
    await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
    if (unauthorized) {
      throw const TimetableImportException('登录已失效，请重新登录');
    }
    final available = results.whereType<TimetableCourse>().toList();
    if (available.isEmpty && failed > 0) {
      throw const TimetableImportException('课程排课读取失败，请检查网络后重试');
    }
    return TimetableImportData(courses: available, failed: failed);
  }
}

class TimetableMergeResult {
  final Planner planner;
  final int added;
  final int unchanged;
  final int keptLocal;
  final int conflicts;
  final int replaced;

  const TimetableMergeResult({
    required this.planner,
    required this.added,
    required this.unchanged,
    required this.keptLocal,
    required this.conflicts,
    required this.replaced,
  });

  bool get changed => added > 0 || replaced > 0;

  String get summary {
    final parts = <String>[];
    if (added > 0) parts.add('导入 $added 个课次');
    if (replaced > 0) parts.add('覆盖 $replaced 个冲突课次');
    if (unchanged > 0) parts.add('已有 $unchanged 个');
    if (keptLocal > 0) parts.add('保留 $keptLocal 个本地修改');
    if (conflicts > 0) parts.add('跳过 $conflicts 个冲突');
    return parts.isEmpty ? '课表没有变化' : parts.join('，');
  }
}

/// 将导入课次并入现有课表。相同的课次不会重复添加；同一编号在本地
/// 被改过时始终保留本地版本。时间冲突默认跳过，只有明确选择覆盖时才
/// 用导入课次替换。作业、点名记录、提醒等其它数据原样保留。
TimetableMergeResult mergeTimetable(
  Planner base,
  Iterable<Lesson> incoming, {
  bool replaceConflicts = false,
}) {
  final planner = Planner.read(base.encode());
  final incomingById = <String, Lesson>{};
  for (final lesson in incoming) {
    incomingById.putIfAbsent(lesson.id, () => lesson);
  }
  final sorted = incomingById.values.toList()
    ..sort((a, b) {
      final order = a.start.compareTo(b.start);
      return order != 0 ? order : a.id.compareTo(b.id);
    });

  var added = 0, unchanged = 0, keptLocal = 0, conflicts = 0, replaced = 0;
  for (final lesson in sorted) {
    final existing = planner.lessons[lesson.id];
    if (existing != null) {
      if (_sameLesson(existing, lesson)) {
        unchanged++;
      } else {
        keptLocal++;
      }
      continue;
    }
    final overlapping = planner.lessons.values
        .where(
          (old) =>
              old.start.isBefore(lesson.end) && lesson.start.isBefore(old.end),
        )
        .toList();
    if (overlapping.isNotEmpty && !replaceConflicts) {
      conflicts++;
      continue;
    }
    if (overlapping.isNotEmpty) {
      for (final old in overlapping) {
        planner.lessons.remove(old.id);
      }
      replaced += overlapping.length;
    }
    planner.put(lesson);
    added++;
  }
  return TimetableMergeResult(
    planner: planner,
    added: added,
    unchanged: unchanged,
    keptLocal: keptLocal,
    conflicts: conflicts,
    replaced: replaced,
  );
}

class _RawPeriod {
  final int? remoteId;
  final DateTime start, end;
  final String room;
  const _RawPeriod(this.remoteId, this.start, this.end, this.room);
}

class _LessonBlock {
  final int? firstId;
  final DateTime start;
  DateTime end;
  final Set<String> rooms;
  int periods = 1;
  _LessonBlock({
    required this.firstId,
    required this.start,
    required this.end,
    required String room,
  }) : rooms = {if (room.isNotEmpty) room};
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

DateTime? _time(Object? value) {
  if (value is! String || value.trim().isEmpty) return null;
  return DateTime.tryParse(value.trim())?.toLocal();
}

String _roomName(Object? value) {
  if (value is String) return value.trim();
  if (value is Map) {
    return '${value['room_name'] ?? value['name'] ?? ''}'.trim();
  }
  return '';
}

String _periodLabel(DateTime start, DateTime end, int periods) {
  final startText = hhmm(start), endText = hhmm(end);
  final first = _periods.indexWhere((slot) => slot.$1 == startText);
  final last = _periods.indexWhere((slot) => slot.$2 == endText);
  if (first >= 0 && last >= first && _periods[first].$1 == startText) {
    return first == last ? '${first + 1} 节' : '${first + 1}–${last + 1} 节';
  }
  return '$periods 节';
}

bool _sameLesson(Lesson a, Lesson b) =>
    a.course == b.course &&
    a.name == b.name &&
    a.room == b.room &&
    a.period == b.period &&
    a.start == b.start &&
    a.end == b.end;

String _networkMessage(DioException error) => switch (error.type) {
  DioExceptionType.connectionTimeout ||
  DioExceptionType.sendTimeout ||
  DioExceptionType.receiveTimeout => '连接超时，请检查网络后重试',
  DioExceptionType.connectionError => '网络连接失败，请检查网络后重试',
  _ => '读取课表失败，请检查网络后重试',
};
