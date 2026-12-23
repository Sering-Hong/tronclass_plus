import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:tronclass/campus/planner.dart';
import 'package:tronclass/tronclass/location/auto_rollcall.dart';
import 'package:tronclass/tronclass/location/location_manager_controller.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/tronclass/location/place_search_service.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';
import 'package:tronclass/utils/coord_transform.dart';

/// 校园地点共享 JSON 导入导出异常。
class CampusLocationTransferException implements Exception {
  final String message;
  const CampusLocationTransferException(this.message);

  @override
  String toString() => message;
}

/// 标准化后的单条导入地点记录（坐标已统一转换为 WGS-84）。
class CampusLocationEntry {
  final String name;
  final String address;
  final double latitude;
  final double longitude;
  final double accuracy;

  const CampusLocationEntry({
    required this.name,
    this.address = '',
    required this.latitude,
    required this.longitude,
    this.accuracy = 30.0,
  });

  LocationSelectionResult toSelectionResult() {
    return LocationSelectionResult(
      latitude: latitude,
      longitude: longitude,
      accuracy: accuracy,
      crs: CoordinateSystem.wgs84,
      name: name,
      address: address.isEmpty ? null : address,
    );
  }
}

/// 解析 `campus_locations_v1` JSON 后的中间结果。
class CampusLocationParseResult {
  final DateTime? exportedAt;
  final List<CampusLocationEntry> entries;
  final int skippedInvalid;
  final int skippedDuplicateInFile;

  const CampusLocationParseResult({
    this.exportedAt,
    required this.entries,
    this.skippedInvalid = 0,
    this.skippedDuplicateInFile = 0,
  });
}

/// 导入收藏与教室记忆库后的汇总统计。
class CampusLocationImportResult {
  final int added;
  final int skippedDuplicates;
  final int skippedInvalid;
  final int seededRooms;

  const CampusLocationImportResult({
    required this.added,
    required this.skippedDuplicates,
    required this.skippedInvalid,
    required this.seededRooms,
  });

  String get summary {
    final parts = <String>['新增 $added 个收藏定位'];
    if (skippedDuplicates > 0) parts.add('跳过重复 $skippedDuplicates 个');
    if (skippedInvalid > 0) parts.add('忽略无效 $skippedInvalid 条');
    if (seededRooms > 0) parts.add('同步教室记忆 $seededRooms 条');
    return parts.join('，');
  }
}

/// `campus_locations_v1` 共享坐标 JSON 的导出与导入工具。
class CampusLocationTransfer {
  CampusLocationTransfer._();

  static const String formatTag = 'campus_locations_v1';

  /// 导出收藏列表为标准 `campus_locations_v1` JSON 字符串（统一转换为 WGS-84）。
  static String exportJson(
    List<SavedLocation> favorites, {
    DateTime? exportedAt,
  }) {
    final timestamp = (exportedAt ?? DateTime.now()).toUtc().toIso8601String();
    final locations = <Map<String, dynamic>>[];
    for (final item in favorites) {
      final wgs = item.wgs84Coords;
      if (!CoordTransform.isValidCoordinate(wgs[0], wgs[1])) {
        continue;
      }
      locations.add(<String, dynamic>{
        'name': item.name,
        'address': item.address,
        'latitude': double.parse(wgs[0].toStringAsFixed(7)),
        'longitude': double.parse(wgs[1].toStringAsFixed(7)),
        'crs': 'wgs84',
      });
    }

    final payload = <String, dynamic>{
      'format': formatTag,
      'exportedAt': timestamp,
      'locations': locations,
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// 建议的导出文件名。
  static String suggestedFileName({DateTime? now}) {
    final time = now ?? DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    return 'campus-locations-'
        '${time.year}${two(time.month)}${two(time.day)}-'
        '${two(time.hour)}${two(time.minute)}.json';
  }

  /// 解析并校验 `campus_locations_v1` JSON，支持 `wgs84` / `gcj02` / `bd09` 自动转换至 WGS-84。
  static CampusLocationParseResult parseJson(String rawJson) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      throw const CampusLocationTransferException('导入内容为空，请先粘贴或选择 JSON 文件');
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      throw const CampusLocationTransferException('JSON 格式无效，请检查内容是否完整');
    }

    if (decoded is! Map) {
      throw const CampusLocationTransferException('JSON 顶层结构必须是对象');
    }
    final map = Map<String, dynamic>.from(decoded);
    if (map['format'] != formatTag) {
      throw const CampusLocationTransferException(
        '不支持的文件格式，需要 format 为 "$formatTag"',
      );
    }

    final rawLocations = map['locations'];
    if (rawLocations is! List) {
      throw const CampusLocationTransferException('缺少有效的 locations 列表');
    }

    final exportedAt = map['exportedAt'] is String
        ? DateTime.tryParse(map['exportedAt'] as String)
        : null;

    final entries = <CampusLocationEntry>[];
    final seenNames = <String>{};
    var skippedInvalid = 0;
    var skippedDuplicateInFile = 0;

    for (final rawItem in rawLocations) {
      if (rawItem is! Map) {
        skippedInvalid++;
        continue;
      }
      final item = Map<String, dynamic>.from(rawItem);
      final name = item['name'] is String ? (item['name'] as String).trim() : '';
      if (name.isEmpty) {
        skippedInvalid++;
        continue;
      }

      final lat = _parseFiniteDouble(item['latitude']);
      final lon = _parseFiniteDouble(item['longitude']);
      if (lat == null ||
          lon == null ||
          !CoordTransform.isValidCoordinate(lat, lon, rejectNullIsland: true)) {
        skippedInvalid++;
        continue;
      }

      final converted = _convertToWgs84(lat, lon, item['crs']);
      if (converted == null ||
          !CoordTransform.isValidCoordinate(
            converted[0],
            converted[1],
            rejectNullIsland: true,
          )) {
        skippedInvalid++;
        continue;
      }

      final normName = normalizeLocationName(name);
      if (normName.isEmpty) {
        skippedInvalid++;
        continue;
      }
      if (!seenNames.add(normName)) {
        skippedDuplicateInFile++;
        continue;
      }

      final address = item['address'] is String
          ? (item['address'] as String).trim()
          : '';
      final rawAccuracy = _parseFiniteDouble(item['accuracy']);
      final accuracy = (rawAccuracy != null && rawAccuracy > 0)
          ? rawAccuracy.clamp(1.0, 100000.0).toDouble()
          : 30.0;

      entries.add(
        CampusLocationEntry(
          name: name,
          address: address,
          latitude: converted[0],
          longitude: converted[1],
          accuracy: accuracy,
        ),
      );
    }

    return CampusLocationParseResult(
      exportedAt: exportedAt,
      entries: entries,
      skippedInvalid: skippedInvalid,
      skippedDuplicateInFile: skippedDuplicateInFile,
    );
  }

  /// 导入 `campus_locations_v1` JSON 到收藏控制器，并按需写入教室记忆库。
  static Future<CampusLocationImportResult> importIntoController({
    required String rawJson,
    required LocationManagerController controller,
    RoomLocationStore? roomStore,
    bool seedRoomStore = true,
  }) async {
    final parsed = parseJson(rawJson);
    var added = 0;
    var skippedDuplicates = parsed.skippedDuplicateInFile;
    var seededRooms = 0;

    for (final entry in parsed.entries) {
      final existing = controller.findMatchingFavorite(
        entry.name,
        latitude: entry.latitude,
        longitude: entry.longitude,
        crs: CoordinateSystem.wgs84,
        thresholdMeters: 35.0,
      );

      if (existing != null) {
        skippedDuplicates++;
      } else {
        await controller.addFavorite(
          name: entry.name,
          address: entry.address,
          latitude: entry.latitude,
          longitude: entry.longitude,
          accuracy: entry.accuracy,
          crs: CoordinateSystem.wgs84,
          selectAfterSave: false,
        );
        added++;
      }

      if (seedRoomStore &&
          roomStore != null &&
          roomStore.load(entry.name) == null) {
        try {
          await roomStore.save(entry.name, entry.toSelectionResult());
          seededRooms++;
        } catch (_) {
          // 教室记忆写入失败不影响收藏导入。
        }
      }
    }

    return CampusLocationImportResult(
      added: added,
      skippedDuplicates: skippedDuplicates,
      skippedInvalid: parsed.skippedInvalid,
      seededRooms: seededRooms,
    );
  }

  static double? _parseFiniteDouble(dynamic value) {
    if (value is num) {
      final parsed = value.toDouble();
      return parsed.isFinite ? parsed : null;
    }
    if (value is String) {
      final parsed = double.tryParse(value.trim());
      if (parsed != null && parsed.isFinite) return parsed;
    }
    return null;
  }

  static List<double>? _convertToWgs84(
    double lat,
    double lon,
    dynamic rawCrs,
  ) {
    if (rawCrs == null) {
      return [lat, lon];
    }
    if (rawCrs is! String) return null;
    final normalized = rawCrs
        .trim()
        .toLowerCase()
        .replaceAll('-', '')
        .replaceAll('_', '');
    switch (normalized) {
      case '':
      case 'wgs84':
        return [lat, lon];
      case 'gcj02':
        return CoordTransform.gcj02ToWgs84(lat, lon);
      case 'bd09':
      case 'bd09ll':
        return CoordTransform.bd09ToWgs84(lat, lon);
      default:
        return null;
    }
  }
}

/// 提取课表中所有去重且非空的上课教室名（保留首次出现的原始展示文本）。
List<String> extractUniqueTimetableRooms(Planner planner) {
  final rooms = <String>[];
  final seen = <String>{};
  for (final lesson in planner.lessons.values) {
    final clean = lesson.room.trim();
    if (clean.isEmpty) continue;
    final key = normalizeLocationName(clean);
    if (key.isEmpty || !seen.add(key)) continue;
    rooms.add(clean);
  }
  return rooms;
}

/// 批量解析课表教室时的实时进度快照。
class BatchRoomResolveProgress {
  final int total;
  final int processed;
  final int resolved;
  final int skippedExisting;
  final int failed;
  final String currentRoom;

  const BatchRoomResolveProgress({
    required this.total,
    required this.processed,
    required this.resolved,
    required this.skippedExisting,
    required this.failed,
    required this.currentRoom,
  });
}

/// 批量解析课表教室结束后的汇总报告。
class BatchRoomResolveResult {
  final int total;
  final int resolved;
  final int skippedExisting;
  final List<String> unresolvedRooms;
  final bool cancelled;

  const BatchRoomResolveResult({
    required this.total,
    required this.resolved,
    required this.skippedExisting,
    required this.unresolvedRooms,
    this.cancelled = false,
  });

  String get summary {
    final parts = <String>[];
    if (cancelled) parts.add('已取消');
    parts.add('新解析收藏 $resolved 间');
    if (skippedExisting > 0) parts.add('已有 $skippedExisting 间已跳过');
    if (unresolvedRooms.isNotEmpty) {
      parts.add('未解析 ${unresolvedRooms.length} 间');
    }
    return parts.join('，');
  }
}

/// 顺序批量解析课表中的所有教室并写入教室记忆库与收藏列表。
///
/// - 已在 [roomStore] 或 [controller.favorites] 中精确匹配的教室直接跳过；
/// - 其余教室顺序调用 [resolveRoomLocationDetailed]，在线检索之间按 [throttleDelay]
///   限速（默认 350ms），避免触发地图 POI 接口限流；
/// - 支持随时通过 [shouldCancel] + [cancelToken] 取消。
Future<BatchRoomResolveResult> batchResolveTimetableRooms({
  required List<String> rooms,
  required LocationManagerController controller,
  required RoomLocationStore roomStore,
  double? nearLat,
  double? nearLon,
  PlaceSearchService? searchService,
  Duration throttleDelay = const Duration(milliseconds: 350),
  bool Function()? shouldCancel,
  CancelToken? cancelToken,
  void Function(BatchRoomResolveProgress progress)? onProgress,
}) async {
  final ownedService = searchService == null;
  final service = searchService ?? PlaceSearchService();
  var processed = 0;
  var resolvedCount = 0;
  var skippedExisting = 0;
  var onlineRequests = 0;
  var cancelled = false;
  final unresolved = <String>[];

  try {
    for (final rawRoom in rooms) {
      if (shouldCancel?.call() == true || cancelToken?.isCancelled == true) {
        cancelled = true;
        break;
      }
      final room = rawRoom.trim();
      if (room.isEmpty) {
        processed++;
        continue;
      }

      onProgress?.call(
        BatchRoomResolveProgress(
          total: rooms.length,
          processed: processed,
          resolved: resolvedCount,
          skippedExisting: skippedExisting,
          failed: unresolved.length,
          currentRoom: room,
        ),
      );

      final cachedRoom = roomStore.load(room);
      final existingFavorite = controller.findMatchingFavorite(room);
      if (cachedRoom != null || existingFavorite != null) {
        // 确保收藏与教室记忆库两端一致（如仅有一侧存在则补齐另一侧）
        if (existingFavorite == null && cachedRoom != null) {
          try {
            await controller.upsertFavoriteLocation(
              name: room,
              address: cachedRoom.address ?? '',
              latitude: cachedRoom.latitude,
              longitude: cachedRoom.longitude,
              accuracy: cachedRoom.accuracy,
              crs: cachedRoom.crs,
              selectAfterSave: false,
            );
          } catch (_) {
            // 忽略异常缓存坐标，避免阻断批量解析
          }
        } else if (cachedRoom == null && existingFavorite != null) {
          try {
            await roomStore.save(room, existingFavorite.toSelectionResult());
          } catch (_) {
            // 忽略非关键缓存补写异常
          }
        }
        skippedExisting++;
        processed++;
        continue;
      }

      if (onlineRequests > 0 && throttleDelay > Duration.zero) {
        await Future<void>.delayed(throttleDelay);
        if (shouldCancel?.call() == true || cancelToken?.isCancelled == true) {
          cancelled = true;
          break;
        }
      }

      ResolvedRoomLocation? detailed;
      try {
        detailed = await resolveRoomLocationDetailed(
          room: room,
          favorites: controller.favorites.toList(),
          store: roomStore,
          nearLat: nearLat,
          nearLon: nearLon,
          searchService: service,
          cancelToken: cancelToken,
        );
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) {
          cancelled = true;
          break;
        }
        detailed = null;
      }
      if (detailed == null ||
          detailed.source == RoomLocationSource.onlineSearch) {
        onlineRequests++;
      }

      if (shouldCancel?.call() == true || cancelToken?.isCancelled == true) {
        cancelled = true;
        break;
      }

      if (detailed != null) {
        await syncConfirmedRoomLocation(
          room: room,
          selection: detailed.selection,
          store: roomStore,
          controller: controller,
          selectAsActive: false,
        );
        resolvedCount++;
      } else {
        unresolved.add(room);
      }
      processed++;
    }
  } finally {
    if (ownedService) {
      service.dispose();
    }
  }

  onProgress?.call(
    BatchRoomResolveProgress(
      total: rooms.length,
      processed: processed,
      resolved: resolvedCount,
      skippedExisting: skippedExisting,
      failed: unresolved.length,
      currentRoom: '',
    ),
  );

  return BatchRoomResolveResult(
    total: rooms.length,
    resolved: resolvedCount,
    skippedExisting: skippedExisting,
    unresolvedRooms: unresolved,
    cancelled: cancelled,
  );
}
