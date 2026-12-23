import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tronclass/campus/planner.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';
import 'package:tronclass/utils/coord_transform.dart';

/// 课表 + 教室坐标联合导出格式标识。
const String campusBundleFormatTag = 'campus_bundle_v1';

/// 联包来源应用标识。
const String campusBundleSourceTag = 'tronclass';

/// Android Intent 直传的安全负载上限（字节，避免触发 Binder TransactionTooLargeException）。
const int chaoxingHandoffMaxBytes = 180000;

/// 联包导出的数量摘要，供弹窗展示精确统计。
class CampusBundleExportSummary {
  final int foldedLessonCount;
  final int locationCount;
  final int rawOccurrenceCount;

  const CampusBundleExportSummary({
    required this.foldedLessonCount,
    required this.locationCount,
    required this.rawOccurrenceCount,
  });
}

/// 联包导出结果（包含序列化后的 JSON 与摘要信息）。
class CampusBundleExportData {
  final String json;
  final int firstWeekDate;
  final CampusBundleExportSummary summary;

  const CampusBundleExportData({
    required this.json,
    required this.firstWeekDate,
    required this.summary,
  });
}

/// 建议的联包导出文件名。
String suggestedCampusBundleFileName() => 'tronclass-campus-bundle.json';

/// 构建 `campus_bundle_v1` 联包导出数据（包含按周折叠后的课表与 WGS-84 教室坐标）。
CampusBundleExportData buildCampusBundleExport(
  Planner planner,
  List<SavedLocation> favorites, {
  Map<String, LocationSelectionResult> rememberedRooms =
      const <String, LocationSelectionResult>{},
  bool includeLocations = true,
  DateTime? exportedAt,
}) {
  final rawLessons = planner.lessons.values.toList(growable: false);
  var firstWeekDate = 0;
  final foldedMap = <(String, String, int, int, int), _FoldedLessonGroup>{};

  if (rawLessons.isNotEmpty) {
    var earliest = rawLessons.first.start;
    for (final lesson in rawLessons.skip(1)) {
      if (lesson.start.isBefore(earliest)) {
        earliest = lesson.start;
      }
    }
    final firstWeekMonday = _mondayMidnightOf(earliest);
    firstWeekDate = firstWeekMonday.millisecondsSinceEpoch;

    for (final lesson in rawLessons) {
      final dayOfWeek = lesson.start.weekday;
      final startMinuteOfDay = lesson.start.hour * 60 + lesson.start.minute;
      final endMinuteOfDay = lesson.end.hour * 60 + lesson.end.minute;
      final lessonMonday = _mondayMidnightOf(lesson.start);
      final weekNum = _computeWeekNumber(firstWeekMonday, lessonMonday);
      final courseId = _extractCourseId(lesson.course);
      final displayName = lesson.name.trim();
      final displayRoom = lesson.room.trim();

      final foldKey = (
        normalizeLocationName(displayName),
        normalizeLocationName(displayRoom),
        dayOfWeek,
        startMinuteOfDay,
        endMinuteOfDay,
      );

      final existing = foldedMap[foldKey];
      if (existing == null) {
        foldedMap[foldKey] = _FoldedLessonGroup(
          courseId: courseId,
          courseName: displayName,
          location: displayRoom,
          dayOfWeek: dayOfWeek,
          startMinuteOfDay: startMinuteOfDay,
          endMinuteOfDay: endMinuteOfDay,
          startTime: hhmm(lesson.start),
          endTime: hhmm(lesson.end),
        )..weeks.add(weekNum);
      } else {
        existing.weeks.add(weekNum);
        if (existing.courseId == 0 && courseId > 0) {
          existing.courseId = courseId;
        }
      }
    }
  }

  final foldedLessons = foldedMap.values.toList(growable: false)
    ..sort((a, b) {
      final dayCmp = a.dayOfWeek.compareTo(b.dayOfWeek);
      if (dayCmp != 0) return dayCmp;
      final startCmp = a.startMinuteOfDay.compareTo(b.startMinuteOfDay);
      if (startCmp != 0) return startCmp;
      final nameCmp = a.courseName.compareTo(b.courseName);
      if (nameCmp != 0) return nameCmp;
      final endCmp = a.endMinuteOfDay.compareTo(b.endMinuteOfDay);
      if (endCmp != 0) return endCmp;
      return a.location.compareTo(b.location);
    });

  final locations = <Map<String, dynamic>>[];
  if (includeLocations) {
    final seenNames = <String>{};

    for (final item in favorites) {
      final name = item.name.trim();
      if (name.isEmpty) continue;
      final norm = normalizeLocationName(name);
      if (norm.isEmpty || seenNames.contains(norm)) continue;

      final wgs = item.wgs84Coords;
      if (!CoordTransform.isValidCoordinate(
        wgs[0],
        wgs[1],
        rejectNullIsland: true,
      )) {
        continue;
      }

      seenNames.add(norm);
      locations.add(<String, dynamic>{
        'name': name,
        'address': item.address.trim(),
        'latitude': double.parse(wgs[0].toStringAsFixed(7)),
        'longitude': double.parse(wgs[1].toStringAsFixed(7)),
        'crs': 'wgs84',
      });
    }

    for (final entry in rememberedRooms.entries) {
      final selection = entry.value;
      final displayName = entry.key.trim().isNotEmpty
          ? entry.key.trim()
          : (selection.name?.trim() ?? '');
      if (displayName.isEmpty) continue;
      final norm = normalizeLocationName(displayName);
      if (norm.isEmpty || seenNames.contains(norm)) continue;

      final wgs = CoordTransform.toWgs84(
        selection.latitude,
        selection.longitude,
        selection.crs,
      );
      if (!CoordTransform.isValidCoordinate(
        wgs[0],
        wgs[1],
        rejectNullIsland: true,
      )) {
        continue;
      }

      seenNames.add(norm);
      locations.add(<String, dynamic>{
        'name': displayName,
        'address': selection.address?.trim() ?? '',
        'latitude': double.parse(wgs[0].toStringAsFixed(7)),
        'longitude': double.parse(wgs[1].toStringAsFixed(7)),
        'crs': 'wgs84',
      });
    }
  }

  final timestamp = (exportedAt ?? DateTime.now()).toUtc().toIso8601String();
  final payload = <String, dynamic>{
    'format': campusBundleFormatTag,
    'exportedAt': timestamp,
    'source': campusBundleSourceTag,
    'firstWeekDate': firstWeekDate,
    'lessons': foldedLessons
        .map((group) => group.toJson())
        .toList(growable: false),
    'locations': locations,
  };

  return CampusBundleExportData(
    json: const JsonEncoder.withIndent('  ').convert(payload),
    firstWeekDate: firstWeekDate,
    summary: CampusBundleExportSummary(
      foldedLessonCount: foldedLessons.length,
      locationCount: locations.length,
      rawOccurrenceCount: rawLessons.length,
    ),
  );
}

/// 导出标准 `campus_bundle_v1` JSON 字符串。
String exportCampusBundleJson(
  Planner planner,
  List<SavedLocation> favorites, {
  Map<String, LocationSelectionResult> rememberedRooms =
      const <String, LocationSelectionResult>{},
  bool includeLocations = true,
  DateTime? exportedAt,
}) {
  return buildCampusBundleExport(
    planner,
    favorites,
    rememberedRooms: rememberedRooms,
    includeLocations: includeLocations,
    exportedAt: exportedAt,
  ).json;
}

/// 若美化后的 JSON 超过直传字节限制，自动压缩为紧凑 JSON 以适配 Android Intent 传输。
String prepareCompactHandoffJson(String json) {
  if (utf8.encode(json).length <= chaoxingHandoffMaxBytes) {
    return json;
  }
  try {
    return jsonEncode(jsonDecode(json));
  } catch (_) {
    return json;
  }
}

DateTime _mondayMidnightOf(DateTime date) {
  return DateTime(date.year, date.month, date.day - (date.weekday - 1));
}

int _computeWeekNumber(DateTime firstWeekMonday, DateTime lessonMonday) {
  final firstUtc = DateTime.utc(
    firstWeekMonday.year,
    firstWeekMonday.month,
    firstWeekMonday.day,
  );
  final lessonUtc = DateTime.utc(
    lessonMonday.year,
    lessonMonday.month,
    lessonMonday.day,
  );
  final rawWeek = (lessonUtc.difference(firstUtc).inDays ~/ 7) + 1;
  return rawWeek < 1 ? 1 : rawWeek;
}

int _extractCourseId(String course) {
  if (!course.startsWith('tc:')) return 0;
  final parsed = int.tryParse(course.substring(3).trim());
  if (parsed == null || parsed <= 0) return 0;
  return parsed;
}

class _FoldedLessonGroup {
  int courseId;
  final String courseName;
  final String location;
  final int dayOfWeek;
  final int startMinuteOfDay;
  final int endMinuteOfDay;
  final String startTime;
  final String endTime;
  final Set<int> weeks = <int>{};

  _FoldedLessonGroup({
    required this.courseId,
    required this.courseName,
    required this.location,
    required this.dayOfWeek,
    required this.startMinuteOfDay,
    required this.endMinuteOfDay,
    required this.startTime,
    required this.endTime,
  });

  Map<String, dynamic> toJson() {
    final sortedWeeks = weeks.toList()..sort();
    return <String, dynamic>{
      'courseId': courseId,
      'classId': 0,
      'courseName': courseName,
      'teacherName': '',
      'dayOfWeek': dayOfWeek,
      'startMinuteOfDay': startMinuteOfDay,
      'endMinuteOfDay': endMinuteOfDay,
      'startTime': startTime,
      'endTime': endTime,
      'location': location,
      'weeks': sortedWeeks.join(','),
    };
  }
}

/// 一键直传至 ClassPulse 的原生调用结果。
enum CampusHandoffStatus {
  sent,
  notInstalled,
  tooLarge,
  unsupportedPlatform,
  error,
}

/// 通过 Android MethodChannel `tronclass/campus_handoff` 将联包直传给 ClassPulse。
class CampusHandoffBridge {
  CampusHandoffBridge._();

  static const MethodChannel _channel = MethodChannel(
    'tronclass/campus_handoff',
  );

  static Future<CampusHandoffStatus> sendToClassPulse(String json) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return CampusHandoffStatus.unsupportedPlatform;
    }
    try {
      final response = await _channel.invokeMapMethod<String, dynamic>(
        'sendToChaoxing',
        <String, dynamic>{'json': json},
      );
      if (response == null) return CampusHandoffStatus.error;
      if (response['ok'] == true) return CampusHandoffStatus.sent;
      return switch (response['reason']) {
        'not_installed' => CampusHandoffStatus.notInstalled,
        'too_large' => CampusHandoffStatus.tooLarge,
        _ => CampusHandoffStatus.error,
      };
    } on MissingPluginException {
      return CampusHandoffStatus.unsupportedPlatform;
    } on PlatformException {
      return CampusHandoffStatus.error;
    }
  }
}
