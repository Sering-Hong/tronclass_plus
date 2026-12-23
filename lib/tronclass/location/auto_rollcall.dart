import 'package:dio/dio.dart';
import 'package:tronclass/campus/planner.dart';
import 'package:tronclass/data/model/tron_class/rollcalls_response/rollcalls_response.dart';
import 'package:tronclass/tronclass/location/location_manager_controller.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/tronclass/location/location_storage.dart';
import 'package:tronclass/tronclass/location/place_search_service.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';

const _finishedStatuses = {
  'on_call',
  'on_call_fine',
  'present',
  'excused',
  'late',
};

/// 一条正在进行中的雷达点名，以及它在课表中对应的那一堂课。
class AutoRollcallTarget {
  final Rollcalls task;
  final Lesson lesson;
  const AutoRollcallTarget({required this.task, required this.lesson});
}

/// 只保留还能作答的雷达点名，待签到优先，其次按点名时间倒序。
List<Rollcalls> activeRadarTasks(Iterable<Rollcalls> rows) {
  final list = rows
      .where(
        (task) =>
            task.rollcallId > 0 &&
            task.isRadar &&
            !task.isExpired &&
            task.rollcallStatus == 'in_progress' &&
            !_finishedStatuses.contains(task.status),
      )
      .toList();
  list.sort((a, b) {
    final pendingA = a.status == 'pending' ? 0 : 1;
    final pendingB = b.status == 'pending' ? 0 : 1;
    final pendingOrder = pendingA.compareTo(pendingB);
    if (pendingOrder != 0) return pendingOrder;
    final timeA =
        DateTime.tryParse(a.rollcallTime)?.millisecondsSinceEpoch ?? 0;
    final timeB =
        DateTime.tryParse(b.rollcallTime)?.millisecondsSinceEpoch ?? 0;
    return timeB.compareTo(timeA);
  });
  return list;
}

/// 把进行中的点名匹配到当前课表的课程和教室。
///
/// 优先按课程编号匹配正在上的课；只有一条点名且课表里只有一堂课时，
/// 即使课表是手工课程、尚未关联畅课编号，也可以直接使用这堂课的地点。
AutoRollcallTarget? matchAutoRollcallTarget({
  required List<Rollcalls> tasks,
  required Planner planner,
  required DateTime now,
}) {
  if (tasks.isEmpty) return null;
  final lessons = planner.lessons.values.toList(growable: false);
  final current = lessons.where((lesson) => lesson.phase(now) != null).toList();

  for (final task in tasks) {
    final course = 'tc:${task.courseId}';
    final matches = current.where((lesson) => lesson.course == course).toList();
    if (matches.isNotEmpty) {
      return AutoRollcallTarget(
        task: task,
        lesson: _nearestLesson(matches, now),
      );
    }
  }

  if (tasks.length == 1 && current.length == 1) {
    return AutoRollcallTarget(task: tasks.first, lesson: current.single);
  }

  for (final task in tasks) {
    final course = 'tc:${task.courseId}';
    final today = lessons
        .where(
          (lesson) =>
              lesson.course == course && dayKey(lesson.start) == dayKey(now),
        )
        .toList();
    if (today.isNotEmpty) {
      return AutoRollcallTarget(task: task, lesson: _nearestLesson(today, now));
    }
  }
  return null;
}

Lesson _nearestLesson(Iterable<Lesson> lessons, DateTime now) {
  return lessons.reduce((a, b) {
    final distanceA = a.start.difference(now).abs();
    final distanceB = b.start.difference(now).abs();
    return distanceA <= distanceB ? a : b;
  });
}

/// 把教室名变成适合地点检索的关键词。
///
/// 地图服务通常能查到“致理楼L1”“汇文楼H3”，但查不到带房间号的
/// “致理楼L1-307”。这里先移除括号说明和房间号，生成楼栋级关键词；
/// 原始教室名始终保留在末尾，便于匹配用户自己收藏的精确教室位置。
List<String> roomSearchCandidates(String rawRoom) {
  final room = rawRoom.trim();
  if (room.isEmpty) return const <String>[];

  var simplified = room.replaceAll(RegExp(r'[（(][^）)]*[）)]'), '').trim();
  simplified = simplified
      .replaceFirst(RegExp(r'\s*[-－—–]\s*[0-9A-Za-z]+\s*$'), '')
      .trim();

  if (simplified == room) {
    final digits = RegExp(
      r'\d+\s*号?\s*(?:教室|机房|实验室|报告厅|室)?\s*$',
    ).firstMatch(simplified);
    if (digits != null && digits.start > 0) {
      final before = simplified.substring(0, digits.start);
      final last = before.isEmpty ? '' : String.fromCharCode(before.runes.last);
      if (RegExp(r'[\u4e00-\u9fff]').hasMatch(last)) {
        simplified = before.trim();
      }
    }
  }

  if (simplified.isEmpty ||
      simplified == room ||
      simplified.length < 2 ||
      !_looksLikePlaceName(simplified)) {
    return <String>[room];
  }
  return <String>[simplified, room];
}

bool _looksLikePlaceName(String value) =>
    RegExp(r'[楼馆院场堂厦栋座区室中心]').hasMatch(value);

/// 记住用户确认过的教室位置，下次自动点名优先复用。
class RoomLocationStore {
  static const String keyPrefix = 'campus.v1.roomLocations';

  final KeyValueStore _store;
  final String scope;

  RoomLocationStore({KeyValueStore? store, this.scope = ''})
    : _store = store ?? GetStorageKeyValueStore();

  String get _key => scope.trim().isEmpty
      ? keyPrefix
      : '$keyPrefix.${Uri.encodeComponent(scope.trim())}';

  String _roomKey(String room) => room.trim().toLowerCase();

  Map<String, dynamic> _readAll() {
    final raw = _store.read<dynamic>(_key);
    if (raw is! Map) return <String, dynamic>{};
    try {
      return Map<String, dynamic>.from(raw);
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  LocationSelectionResult? load(String room) {
    final value = _readAll()[_roomKey(room)];
    if (value is! Map) return null;
    try {
      return LocationSelectionResult.fromMap(Map<String, dynamic>.from(value));
    } catch (_) {
      return null;
    }
  }

  Map<String, LocationSelectionResult> loadAll() {
    final raw = _readAll();
    final result = <String, LocationSelectionResult>{};
    for (final entry in raw.entries) {
      final value = entry.value;
      if (value is! Map) continue;
      try {
        final selection = LocationSelectionResult.fromMap(
          Map<String, dynamic>.from(value),
        );
        final displayName = (selection.name?.trim().isNotEmpty == true)
            ? selection.name!.trim()
            : entry.key.trim();
        if (displayName.isEmpty) continue;
        result[displayName] = selection;
      } catch (_) {
        // 忽略损坏的教室记忆条目
      }
    }
    return result;
  }

  Future<void> save(String room, LocationSelectionResult selection) async {
    final clean = room.trim();
    if (clean.isEmpty) return;
    final all = _readAll();
    all[_roomKey(clean)] = selection.toMap();
    await _store.write(_key, all);
  }
}

/// 教室坐标解析结果的来源，用于区分“已确认/已收藏”与“首次在线检索”。
enum RoomLocationSource { roomStore, favorite, onlineSearch }

/// 带来源信息的教室位置解析结果。
class ResolvedRoomLocation {
  final LocationSelectionResult selection;
  final RoomLocationSource source;
  final SavedLocation? matchedFavorite;

  const ResolvedRoomLocation({
    required this.selection,
    required this.source,
    this.matchedFavorite,
  });

  /// 是否来自本地已确认记忆或收藏列表（可直接用于快捷直达）。
  bool get isKnown =>
      source == RoomLocationSource.roomStore ||
      source == RoomLocationSource.favorite;
}

/// 判断自动点名时是否可以跳过地图选点确认，直接切换定位并开始点名。
///
/// 只有在开启「已收藏教室一键直达」、非强制重选、且教室已存在于本地收藏或
/// 教室记忆库中时才跳过；首次在线检索或未解析到的教室始终先走地图确认。
bool shouldSkipLocationPickerForAutoRollcall({
  required bool quickAutoRollcallEnabled,
  required bool forcePicker,
  required ResolvedRoomLocation? resolved,
}) {
  if (forcePicker || !quickAutoRollcallEnabled || resolved == null) {
    return false;
  }
  return resolved.isKnown;
}

/// 将已确认或已解析的教室位置同步写入教室记忆库与收藏列表，
/// 并可选地切换为首页当前生效定位。
Future<SavedLocation> syncConfirmedRoomLocation({
  required String room,
  required LocationSelectionResult selection,
  required RoomLocationStore store,
  required LocationManagerController controller,
  bool selectAsActive = true,
}) async {
  final cleanRoom = room.trim();
  final resolvedName = cleanRoom.isNotEmpty
      ? cleanRoom
      : ((selection.name?.trim().isNotEmpty == true)
            ? selection.name!.trim()
            : '未命名教室');
  final resolvedAddress = selection.address?.trim() ?? '';
  final normalizedSelection = LocationSelectionResult(
    latitude: selection.latitude,
    longitude: selection.longitude,
    accuracy: selection.accuracy,
    crs: selection.crs,
    name: resolvedName,
    address: resolvedAddress.isNotEmpty ? resolvedAddress : null,
  );

  if (cleanRoom.isNotEmpty) {
    try {
      await store.save(cleanRoom, normalizedSelection);
    } catch (_) {
      // 教室位置记忆写入失败不阻断收藏与点名主流程。
    }
  }

  return controller.upsertFavoriteLocation(
    name: resolvedName,
    address: resolvedAddress,
    latitude: normalizedSelection.latitude,
    longitude: normalizedSelection.longitude,
    accuracy: normalizedSelection.accuracy,
    crs: normalizedSelection.crs,
    selectAfterSave: selectAsActive,
  );
}

/// 按“已确认位置 → 本地收藏 → 在线地点检索”的顺序解析教室坐标，并标注来源。
/// 找不到时返回 null，由地图页交给用户手动点选，不虚构坐标。
Future<ResolvedRoomLocation?> resolveRoomLocationDetailed({
  required String room,
  required List<SavedLocation> favorites,
  required RoomLocationStore store,
  double? nearLat,
  double? nearLon,
  PlaceSearchService? searchService,
  CancelToken? cancelToken,
}) async {
  final cached = store.load(room);
  if (cached != null) {
    return ResolvedRoomLocation(
      selection: cached,
      source: RoomLocationSource.roomStore,
    );
  }

  final normRoom = normalizeLocationName(room);
  if (normRoom.isNotEmpty) {
    for (final fav in favorites) {
      if (normalizeLocationName(fav.name) == normRoom) {
        final coords = fav.wgs84Coords;
        final trimmedAddress = fav.address.trim();
        return ResolvedRoomLocation(
          selection: LocationSelectionResult(
            latitude: coords[0],
            longitude: coords[1],
            accuracy: fav.accuracy,
            crs: CoordinateSystem.wgs84,
            name: room,
            address: trimmedAddress.isNotEmpty ? trimmedAddress : fav.name,
          ),
          source: RoomLocationSource.favorite,
          matchedFavorite: fav,
        );
      }
    }
  }

  final candidates = roomSearchCandidates(room);
  final favoriteQueries = <String>[];
  void addQuery(String value) {
    final query = value.trim();
    if (query.isNotEmpty && !favoriteQueries.contains(query)) {
      favoriteQueries.add(query);
    }
  }

  addQuery(room);
  for (final query in candidates) {
    addQuery(query);
  }
  for (final query in favoriteQueries) {
    final matches = PlaceSearchService.matchFavorites(
      query,
      favorites,
      nearLat: nearLat,
      nearLon: nearLon,
    );
    if (matches.isNotEmpty) {
      final first = matches.first;
      SavedLocation? matchedFav;
      if (first.favoriteId != null) {
        for (final item in favorites) {
          if (item.id == first.favoriteId) {
            matchedFav = item;
            break;
          }
        }
      }
      return ResolvedRoomLocation(
        selection: _selectionFromPlace(first, room, favorites),
        source: RoomLocationSource.favorite,
        matchedFavorite: matchedFav,
      );
    }
  }

  final service = searchService ?? PlaceSearchService();
  try {
    for (final query in candidates) {
      if (cancelToken?.isCancelled == true) return null;
      final outcome = await service.search(
        query,
        favorites: favorites,
        nearLat: nearLat,
        nearLon: nearLon,
        cancelToken: cancelToken,
      );
      if (outcome.results.isNotEmpty) {
        return ResolvedRoomLocation(
          selection: _selectionFromPlace(outcome.results.first, room, favorites),
          source: RoomLocationSource.onlineSearch,
        );
      }
    }
  } on DioException catch (e) {
    if (e.type == DioExceptionType.cancel) rethrow;
    return null;
  } catch (_) {
    return null;
  } finally {
    if (searchService == null) {
      service.dispose();
    }
  }
  return null;
}

/// 按“已确认位置 → 本地收藏 → 在线地点检索”的顺序解析教室坐标。
/// 找不到时返回 null，由地图页交给用户手动点选，不虚构坐标。
Future<LocationSelectionResult?> resolveRoomLocation({
  required String room,
  required List<SavedLocation> favorites,
  required RoomLocationStore store,
  double? nearLat,
  double? nearLon,
  PlaceSearchService? searchService,
}) async {
  final detailed = await resolveRoomLocationDetailed(
    room: room,
    favorites: favorites,
    store: store,
    nearLat: nearLat,
    nearLon: nearLon,
    searchService: searchService,
  );
  return detailed?.selection;
}

LocationSelectionResult _selectionFromPlace(
  PlaceSearchResult place,
  String room,
  List<SavedLocation> favorites,
) {
  SavedLocation? favorite;
  if (place.favoriteId != null) {
    for (final item in favorites) {
      if (item.id == place.favoriteId) {
        favorite = item;
        break;
      }
    }
  }
  final coords = favorite?.wgs84Coords ?? place.wgs84Coords;
  final address = place.address.trim();
  return LocationSelectionResult(
    latitude: coords[0],
    longitude: coords[1],
    accuracy: favorite?.accuracy ?? 30.0,
    crs: CoordinateSystem.wgs84,
    name: room,
    address: address.isNotEmpty ? address : place.name,
  );
}
