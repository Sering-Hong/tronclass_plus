import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:geocoding/geocoding.dart';
import 'package:tronclass/data/get_storage.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/tronclass/location/location_storage.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';
import 'package:tronclass/utils/coord_transform.dart';

/// 地点搜索结果来源
enum PlaceSearchSource {
  favorite,
  coordinate,
  nominatim,
  photon,
  nativeGeocoder,
}

/// 单条地点/POI 搜索结果
class PlaceSearchResult {
  final String name;
  final String address;
  final double latitude;
  final double longitude;
  final CoordinateSystem crs;
  final PlaceSearchSource source;
  final String? favoriteId;
  final double? distanceMeters;

  const PlaceSearchResult({
    required this.name,
    required this.address,
    required this.latitude,
    required this.longitude,
    this.crs = CoordinateSystem.wgs84,
    required this.source,
    this.favoriteId,
    this.distanceMeters,
  });

  /// 统一转换为 WGS-84 坐标 `[lat, lon]`
  List<double> get wgs84Coords =>
      CoordTransform.toWgs84(latitude, longitude, crs);

  /// 格式化与参考点的距离（如 `"320 m"`、`"2.4 km"`）
  String? get formattedDistance {
    final meters = distanceMeters;
    if (meters == null || !meters.isFinite || meters < 0) {
      return null;
    }
    if (meters < 999.5) {
      return '${meters.round()} m';
    }
    final km = meters / 1000.0;
    if (km < 100.0) {
      return '${km.toStringAsFixed(1)} km';
    }
    return '${km.round()} km';
  }

  /// 归一化地点名称，便于去重比较
  String get normalizedName => normalizeName(name);

  /// 去重键：归一化名称 + 约 30m 网格单元
  String get dedupKey {
    final wgs = wgs84Coords;
    // 0.00027° 纬度约 30m
    const cellSize = 0.00027;
    final latCell = (wgs[0] / cellSize).round();
    final lonCell = (wgs[1] / cellSize).round();
    return '$normalizedName@$latCell,$lonCell';
  }

  /// 计算当前结果与另一条结果在 WGS-84 下的球面距离（米）
  double distanceTo(PlaceSearchResult other) {
    final a = wgs84Coords;
    final b = other.wgs84Coords;
    return CoordTransform.distanceMeters(a[0], a[1], b[0], b[1]);
  }

  /// 判断是否与另一条结果属于近似重复 POI（约 25m 内或同名约 30m 内）
  bool isNearDuplicateOf(
    PlaceSearchResult other, {
    double distanceThresholdMeters = 25.0,
    double sameNameThresholdMeters = 35.0,
  }) {
    if (favoriteId != null &&
        other.favoriteId != null &&
        favoriteId == other.favoriteId) {
      return true;
    }
    final distance = distanceTo(other);
    final sameName =
        normalizedName.isNotEmpty && normalizedName == other.normalizedName;
    if (sameName && distance <= sameNameThresholdMeters) {
      return true;
    }
    if (dedupKey == other.dedupKey && normalizedName.isNotEmpty) {
      return true;
    }
    return distance <= distanceThresholdMeters;
  }

  PlaceSearchResult copyWith({
    String? name,
    String? address,
    double? latitude,
    double? longitude,
    CoordinateSystem? crs,
    PlaceSearchSource? source,
    String? favoriteId,
    bool clearFavoriteId = false,
    double? distanceMeters,
    bool clearDistanceMeters = false,
  }) {
    return PlaceSearchResult(
      name: name ?? this.name,
      address: address ?? this.address,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      crs: crs ?? this.crs,
      source: source ?? this.source,
      favoriteId: clearFavoriteId ? null : (favoriteId ?? this.favoriteId),
      distanceMeters: clearDistanceMeters
          ? null
          : (distanceMeters ?? this.distanceMeters),
    );
  }

  static String normalizeName(String raw) {
    return raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[\s,，.。·\-_/\\()（）【】\[\]]+'), '');
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PlaceSearchResult &&
        other.name == name &&
        other.address == address &&
        other.latitude == latitude &&
        other.longitude == longitude &&
        other.crs == crs &&
        other.source == source &&
        other.favoriteId == favoriteId &&
        other.distanceMeters == distanceMeters;
  }

  @override
  int get hashCode => Object.hash(
    name,
    address,
    latitude,
    longitude,
    crs,
    source,
    favoriteId,
    distanceMeters,
  );

  @override
  String toString() =>
      'PlaceSearchResult(name: $name, source: ${source.name}, '
      'lat: $latitude, lon: $longitude, crs: ${crs.name})';
}

/// 单次地点搜索的聚合返回结果
class PlaceSearchOutcome {
  final List<PlaceSearchResult> results;
  final String? warningMessage;
  final bool onlineSucceeded;

  const PlaceSearchOutcome({
    this.results = const <PlaceSearchResult>[],
    this.warningMessage,
    this.onlineSucceeded = true,
  });

  bool get isEmpty => results.isEmpty;
  bool get isNotEmpty => results.isNotEmpty;
}

/// 系统原生地理编码回调，便于单元测试注入
typedef NativeGeocodeCallback = Future<List<Location>> Function(String address);

/// 多源地点/POI 搜索服务：
/// 1. 直接经纬度解析
/// 2. 本地收藏匹配
/// 3. Nominatim (OSM) 在线检索（支持附近 viewbox 软加权）
/// 4. Photon (Komoot/OSM) 在线补全与兜底
/// 5. 系统原生地理编码（适配大陆无代理环境）
/// 6. 最近搜索历史持久化
class PlaceSearchService {
  static const String historyStorageKey = GetStorageKeys.placeSearchHistory;
  static const int maxHistoryCount = 10;

  static const String nominatimEndpoint =
      'https://nominatim.openstreetmap.org/search';
  static const String photonEndpoint = 'https://photon.komoot.io/api/';
  static const String userAgent =
      'TronClassPlus/1.6.0 (https://github.com/wilinz/tronclass_plus)';

  static const Duration nominatimTimeout = Duration(seconds: 6);
  static const Duration photonTimeout = Duration(seconds: 5);
  static const Duration nativeGeocoderTimeout = Duration(seconds: 5);

  static const double _viewboxDeltaDegrees = 0.25;
  static const int _minNominatimResultsBeforeFallback = 3;

  static final RegExp _coordPattern = RegExp(
    r'^([+-]?\d+(?:\.\d+)?)\s*(?:[,，;；]\s*|\s+)([+-]?\d+(?:\.\d+)?)$',
  );

  final Dio _dio;
  final bool _ownsDio;
  final KeyValueStore _store;
  final NativeGeocodeCallback? _nativeGeocoder;

  PlaceSearchService({
    Dio? dio,
    KeyValueStore? store,
    NativeGeocodeCallback? nativeGeocoder,
  }) : _ownsDio = dio == null,
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: nominatimTimeout,
               receiveTimeout: nominatimTimeout,
               headers: const {
                 'User-Agent': userAgent,
                 'Accept': 'application/json',
               },
             ),
           ),
       _store = store ?? GetStorageKeyValueStore(),
       _nativeGeocoder = nativeGeocoder;

  /// 释放内部创建的 Dio 连接池（外部注入的 Dio 不关闭）
  void dispose() {
    if (_ownsDio) {
      _dio.close();
    }
  }

  /// 解析直接输入的经纬度字符串，支持：
  /// `"25.2854, 110.3290"`、`"25.2854，110.3290"`、`"25.2854 110.3290"` 等格式
  static PlaceSearchResult? tryParseCoordinateQuery(
    String query, {
    double? nearLat,
    double? nearLon,
    CoordinateSystem crs = CoordinateSystem.wgs84,
  }) {
    var normalized = query.trim();
    if (normalized.isEmpty) return null;

    if ((normalized.startsWith('(') && normalized.endsWith(')')) ||
        (normalized.startsWith('（') && normalized.endsWith('）'))) {
      normalized = normalized.substring(1, normalized.length - 1).trim();
    }

    final match = _coordPattern.firstMatch(normalized);
    if (match == null) return null;

    final lat = _parseFiniteDouble(match.group(1));
    final lon = _parseFiniteDouble(match.group(2));
    if (lat == null || lon == null || !_isValidLatLon(lat, lon)) {
      return null;
    }

    final wgs = CoordTransform.toWgs84(lat, lon, crs);
    final distance = _computeDistance(nearLat, nearLon, wgs[0], wgs[1]);
    final crsLabel = crs == CoordinateSystem.gcj02 ? 'GCJ-02' : 'WGS-84';

    return PlaceSearchResult(
      name: '${lat.toStringAsFixed(6)}, ${lon.toStringAsFixed(6)}',
      address: '直达坐标 · $crsLabel',
      latitude: lat,
      longitude: lon,
      crs: crs,
      source: PlaceSearchSource.coordinate,
      distanceMeters: distance,
    );
  }

  /// 在本地收藏位置中进行不区分大小写的关键词匹配，并按置顶/相关性/距离排序
  static List<PlaceSearchResult> matchFavorites(
    String query,
    List<SavedLocation> favorites, {
    double? nearLat,
    double? nearLon,
  }) {
    final trimmed = query.trim();
    if (trimmed.isEmpty || favorites.isEmpty) {
      return const <PlaceSearchResult>[];
    }

    final lowerQuery = trimmed.toLowerCase();
    final tokens = lowerQuery
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .toList(growable: false);

    final matched = <_ScoredFavorite>[];
    final seenIds = <String>{};

    for (final fav in favorites) {
      if (!seenIds.add(fav.id)) continue;

      final nameLower = fav.name.trim().toLowerCase();
      final addressLower = fav.address.trim().toLowerCase();

      int? rank;
      if (nameLower == lowerQuery) {
        rank = 0;
      } else if (nameLower.startsWith(lowerQuery)) {
        rank = 1;
      } else if (nameLower.contains(lowerQuery)) {
        rank = 2;
      } else if (addressLower.contains(lowerQuery)) {
        rank = 3;
      } else if (tokens.length > 1) {
        final combined = '$nameLower $addressLower';
        if (tokens.every(combined.contains)) {
          rank = 4;
        }
      }

      if (rank == null) continue;

      final wgs = fav.wgs84Coords;
      final distance = _computeDistance(nearLat, nearLon, wgs[0], wgs[1]);
      final result = PlaceSearchResult(
        name: fav.name,
        address: fav.address.isNotEmpty ? fav.address : fav.formattedCoords,
        latitude: fav.latitude,
        longitude: fav.longitude,
        crs: fav.crs,
        source: PlaceSearchSource.favorite,
        favoriteId: fav.id,
        distanceMeters: distance,
      );
      matched.add(_ScoredFavorite(fav: fav, result: result, rank: rank));
    }

    matched.sort((a, b) {
      if (a.fav.isPinned != b.fav.isPinned) {
        return a.fav.isPinned ? -1 : 1;
      }
      final rankCmp = a.rank.compareTo(b.rank);
      if (rankCmp != 0) return rankCmp;

      final distA = a.result.distanceMeters;
      final distB = b.result.distanceMeters;
      if (distA != null && distB != null) {
        final distCmp = distA.compareTo(distB);
        if (distCmp != 0) return distCmp;
      } else if (distA != null || distB != null) {
        return distA != null ? -1 : 1;
      }

      final updatedCmp = b.fav.updatedAt.compareTo(a.fav.updatedAt);
      if (updatedCmp != 0) return updatedCmp;
      return a.fav.id.compareTo(b.fav.id);
    });

    return matched.map((item) => item.result).toList(growable: false);
  }

  /// 执行多源瀑布流搜索（坐标直达 + 本地收藏 + Nominatim + Photon + 系统原生地理编码）
  Future<PlaceSearchOutcome> search(
    String rawQuery, {
    List<SavedLocation> favorites = const <SavedLocation>[],
    double? nearLat,
    double? nearLon,
    CancelToken? cancelToken,
  }) async {
    final query = rawQuery.trim();
    if (query.isEmpty) {
      return const PlaceSearchOutcome();
    }

    _throwIfCancelled(cancelToken);

    final validNearLat = _isValidCoordinate(nearLat, nearLon) ? nearLat : null;
    final validNearLon = _isValidCoordinate(nearLat, nearLon) ? nearLon : null;

    // Step 1: 直接坐标解析 + 本地收藏匹配
    final coordinateMatch = tryParseCoordinateQuery(
      query,
      nearLat: validNearLat,
      nearLon: validNearLon,
    );
    final favoriteMatches = matchFavorites(
      query,
      favorites,
      nearLat: validNearLat,
      nearLon: validNearLon,
    );

    // 若用户输入的是精确经纬度，直接返回本地坐标结果，避免无谓等待在线超时
    if (coordinateMatch != null) {
      return PlaceSearchOutcome(
        results: _mergeAndDeduplicate(
          coordinateMatch: coordinateMatch,
          favoriteMatches: favoriteMatches,
          onlineResults: const <PlaceSearchResult>[],
          nearLat: validNearLat,
          nearLon: validNearLon,
        ),
        onlineSucceeded: true,
      );
    }

    final onlineResults = <PlaceSearchResult>[];
    var nominatimSucceeded = false;
    var photonSucceeded = false;
    var nativeSucceeded = false;

    // Step 2: Nominatim 在线检索
    final nominatimAttempt = await _searchNominatim(
      query,
      nearLat: validNearLat,
      nearLon: validNearLon,
      cancelToken: cancelToken,
    );
    nominatimSucceeded = nominatimAttempt.succeeded;
    onlineResults.addAll(nominatimAttempt.results);

    _throwIfCancelled(cancelToken);

    // Step 3: 若 Nominatim 失败或结果不足 3 条，使用 Photon 补全/兜底
    if (!nominatimSucceeded ||
        onlineResults.length < _minNominatimResultsBeforeFallback) {
      final photonAttempt = await _searchPhoton(
        query,
        nearLat: validNearLat,
        nearLon: validNearLon,
        cancelToken: cancelToken,
      );
      photonSucceeded = photonAttempt.succeeded;
      onlineResults.addAll(photonAttempt.results);
    }

    _throwIfCancelled(cancelToken);

    // Step 4: 若两个 OSM 源均失败或无结果（且非 Web），回退到系统原生地理编码
    final shouldTryNative =
        onlineResults.isEmpty && (!kIsWeb || _nativeGeocoder != null);
    if (shouldTryNative) {
      final nativeAttempt = await _searchNativeGeocoder(
        query,
        nearLat: validNearLat,
        nearLon: validNearLon,
        cancelToken: cancelToken,
      );
      nativeSucceeded = nativeAttempt.succeeded;
      onlineResults.addAll(nativeAttempt.results);
    }

    _throwIfCancelled(cancelToken);

    // Step 5: 距离补齐、去重并按优先级合并
    final merged = _mergeAndDeduplicate(
      coordinateMatch: null,
      favoriteMatches: favoriteMatches,
      onlineResults: onlineResults,
      nearLat: validNearLat,
      nearLon: validNearLon,
    );

    final onlineSucceeded =
        nominatimSucceeded ||
        photonSucceeded ||
        (nativeSucceeded && onlineResults.isNotEmpty);

    String? warningMessage;
    if (!onlineSucceeded) {
      warningMessage = favoriteMatches.isNotEmpty
          ? '在线地点搜索暂时不可用（如在大陆可检查网络/代理），已显示本地匹配结果'
          : '在线地点搜索暂时不可用（如在大陆可检查网络/代理），可输入经纬度或拖动地图选点';
    }

    return PlaceSearchOutcome(
      results: merged,
      warningMessage: warningMessage,
      onlineSucceeded: onlineSucceeded,
    );
  }

  /// 解析 Nominatim `jsonv2` 响应
  static List<PlaceSearchResult> parseNominatimResponse(
    dynamic data, {
    double? nearLat,
    double? nearLon,
  }) {
    final decoded = _decodeJsonIfNeeded(data);
    if (decoded is! List) {
      return const <PlaceSearchResult>[];
    }

    final results = <PlaceSearchResult>[];
    for (final rawItem in decoded) {
      if (rawItem is! Map) continue;
      final item = Map<String, dynamic>.from(rawItem);

      final lat = _parseFiniteDouble(item['lat']);
      final lon = _parseFiniteDouble(item['lon']);
      if (lat == null || lon == null || !_isValidLatLon(lat, lon)) continue;

      final displayName = _readTrimmedString(item['display_name']);
      var name = _readTrimmedString(item['name']);
      if (name.isEmpty && displayName.isNotEmpty) {
        name = displayName.split(',').first.trim();
      }
      if (name.isEmpty) {
        name = '${lat.toStringAsFixed(6)}, ${lon.toStringAsFixed(6)}';
      }

      final address = _formatNominatimAddress(
        item['address'],
        name: name,
        displayName: displayName,
      );

      final distance = _computeDistance(nearLat, nearLon, lat, lon);
      results.add(
        PlaceSearchResult(
          name: name,
          address: address,
          latitude: lat,
          longitude: lon,
          crs: CoordinateSystem.wgs84,
          source: PlaceSearchSource.nominatim,
          distanceMeters: distance,
        ),
      );
    }
    return results;
  }

  /// 解析 Photon GeoJSON 响应（注意 GeoJSON coordinates 为 `[lon, lat]`）
  static List<PlaceSearchResult> parsePhotonResponse(
    dynamic data, {
    double? nearLat,
    double? nearLon,
  }) {
    final decoded = _decodeJsonIfNeeded(data);
    if (decoded is! Map) {
      return const <PlaceSearchResult>[];
    }

    final rawFeatures = decoded['features'];
    if (rawFeatures is! List) {
      return const <PlaceSearchResult>[];
    }

    final results = <PlaceSearchResult>[];
    for (final rawFeature in rawFeatures) {
      if (rawFeature is! Map) continue;
      final feature = Map<String, dynamic>.from(rawFeature);

      final geometry = feature['geometry'];
      if (geometry is! Map) continue;
      final coordinates = geometry['coordinates'];
      if (coordinates is! List || coordinates.length < 2) continue;

      // GeoJSON 规范：coordinates[0] 为经度 lon，coordinates[1] 为纬度 lat
      final lon = _parseFiniteDouble(coordinates[0]);
      final lat = _parseFiniteDouble(coordinates[1]);
      if (lat == null || lon == null || !_isValidLatLon(lat, lon)) continue;

      final rawProps = feature['properties'];
      final props = rawProps is Map
          ? Map<String, dynamic>.from(rawProps)
          : const <String, dynamic>{};

      final street = _readTrimmedString(props['street']);
      final houseNumber = _readTrimmedString(props['housenumber']);
      final streetLine = _joinNonEmpty([street, houseNumber], separator: ' ');

      var name = _readTrimmedString(props['name']);
      if (name.isEmpty) {
        name = _firstNonEmpty([
          streetLine,
          _readTrimmedString(props['locality']),
          _readTrimmedString(props['district']),
          _readTrimmedString(props['city']),
          _readTrimmedString(props['county']),
          _readTrimmedString(props['state']),
          _readTrimmedString(props['country']),
        ]);
      }
      if (name.isEmpty) {
        name = '${lat.toStringAsFixed(6)}, ${lon.toStringAsFixed(6)}';
      }

      final address = _formatPhotonAddress(
        props,
        name: name,
        streetLine: streetLine,
      );

      final distance = _computeDistance(nearLat, nearLon, lat, lon);
      results.add(
        PlaceSearchResult(
          name: name,
          address: address,
          latitude: lat,
          longitude: lon,
          crs: CoordinateSystem.wgs84,
          source: PlaceSearchSource.photon,
          distanceMeters: distance,
        ),
      );
    }
    return results;
  }

  /// 读取最近搜索历史（最多 [maxHistoryCount] 条，防御性解析）
  List<String> loadHistory() {
    try {
      final raw = _store.read<List<dynamic>>(historyStorageKey);
      if (raw == null) return <String>[];

      final history = <String>[];
      final seenLower = <String>{};
      for (final entry in raw) {
        if (entry is! String) continue;
        final trimmed = entry.trim();
        if (trimmed.isEmpty) continue;
        if (!seenLower.add(trimmed.toLowerCase())) continue;
        history.add(trimmed);
        if (history.length >= maxHistoryCount) break;
      }
      return history;
    } catch (_) {
      return <String>[];
    }
  }

  /// 添加搜索历史（去重、置顶并限制最多 [maxHistoryCount] 条）
  Future<void> addHistory(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    final current = loadHistory();
    final targetLower = trimmed.toLowerCase();
    final updated = <String>[
      trimmed,
      ...current.where((item) => item.toLowerCase() != targetLower),
    ];
    final capped = updated.length > maxHistoryCount
        ? updated.sublist(0, maxHistoryCount)
        : updated;
    await _store.write(historyStorageKey, capped);
  }

  /// 删除单条搜索历史
  Future<void> removeHistory(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    final current = loadHistory();
    final targetLower = trimmed.toLowerCase();
    final updated = current
        .where((item) => item.toLowerCase() != targetLower)
        .toList(growable: false);
    await _store.write(historyStorageKey, updated);
  }

  /// 清空搜索历史
  Future<void> clearHistory() async {
    await _store.write(historyStorageKey, const <String>[]);
  }

  Future<_ProviderAttempt> _searchNominatim(
    String query, {
    double? nearLat,
    double? nearLon,
    CancelToken? cancelToken,
  }) async {
    final queryParams = <String, dynamic>{
      'q': query,
      'format': 'jsonv2',
      'addressdetails': 1,
      'limit': 8,
      'accept-language': 'zh-CN,zh;q=0.9,en;q=0.8',
    };

    if (nearLat != null && nearLon != null) {
      final left = (nearLon - _viewboxDeltaDegrees).clamp(-180.0, 180.0);
      final right = (nearLon + _viewboxDeltaDegrees).clamp(-180.0, 180.0);
      final top = (nearLat + _viewboxDeltaDegrees).clamp(-90.0, 90.0);
      final bottom = (nearLat - _viewboxDeltaDegrees).clamp(-90.0, 90.0);
      // 不设 bounded=1，既优先附近校园 POI，也保留远距离地点召回
      queryParams['viewbox'] =
          '${left.toStringAsFixed(6)},${top.toStringAsFixed(6)},'
          '${right.toStringAsFixed(6)},${bottom.toStringAsFixed(6)}';
    }

    try {
      final response = await _dio.get<dynamic>(
        nominatimEndpoint,
        queryParameters: queryParams,
        cancelToken: cancelToken,
        options: Options(
          receiveTimeout: nominatimTimeout,
          headers: const {
            'User-Agent': userAgent,
            'Accept': 'application/json',
            'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
          },
        ),
      );
      final status = response.statusCode ?? 0;
      if (status < 200 || status >= 300) {
        return const _ProviderAttempt(succeeded: false);
      }
      final parsed = parseNominatimResponse(
        response.data,
        nearLat: nearLat,
        nearLon: nearLon,
      );
      return _ProviderAttempt(succeeded: true, results: parsed);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) {
        rethrow;
      }
      return const _ProviderAttempt(succeeded: false);
    } catch (_) {
      return const _ProviderAttempt(succeeded: false);
    }
  }

  Future<_ProviderAttempt> _searchPhoton(
    String query, {
    double? nearLat,
    double? nearLon,
    CancelToken? cancelToken,
  }) async {
    final queryParams = <String, dynamic>{'q': query, 'limit': 8};
    if (nearLat != null && nearLon != null) {
      queryParams['lat'] = nearLat;
      queryParams['lon'] = nearLon;
    }

    try {
      final response = await _dio.get<dynamic>(
        photonEndpoint,
        queryParameters: queryParams,
        cancelToken: cancelToken,
        options: Options(
          receiveTimeout: photonTimeout,
          headers: const {
            'User-Agent': userAgent,
            'Accept': 'application/json',
          },
        ),
      );
      final status = response.statusCode ?? 0;
      if (status < 200 || status >= 300) {
        return const _ProviderAttempt(succeeded: false);
      }
      final parsed = parsePhotonResponse(
        response.data,
        nearLat: nearLat,
        nearLon: nearLon,
      );
      return _ProviderAttempt(succeeded: true, results: parsed);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) {
        rethrow;
      }
      return const _ProviderAttempt(succeeded: false);
    } catch (_) {
      return const _ProviderAttempt(succeeded: false);
    }
  }

  Future<_ProviderAttempt> _searchNativeGeocoder(
    String query, {
    double? nearLat,
    double? nearLon,
    CancelToken? cancelToken,
  }) async {
    _throwIfCancelled(cancelToken);
    final callback = _nativeGeocoder ?? locationFromAddress;
    try {
      final locations = await callback(query).timeout(nativeGeocoderTimeout);
      _throwIfCancelled(cancelToken);

      final results = <PlaceSearchResult>[];
      for (final loc in locations) {
        if (!_isValidCoordinate(loc.latitude, loc.longitude)) continue;
        final distance = _computeDistance(
          nearLat,
          nearLon,
          loc.latitude,
          loc.longitude,
        );
        results.add(
          PlaceSearchResult(
            name: query,
            address:
                '系统地理编码 · ${loc.latitude.toStringAsFixed(6)}, ${loc.longitude.toStringAsFixed(6)}',
            latitude: loc.latitude,
            longitude: loc.longitude,
            crs: CoordinateSystem.wgs84,
            source: PlaceSearchSource.nativeGeocoder,
            distanceMeters: distance,
          ),
        );
      }
      return _ProviderAttempt(succeeded: true, results: results);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) {
        rethrow;
      }
      return const _ProviderAttempt(succeeded: false);
    } catch (_) {
      return const _ProviderAttempt(succeeded: false);
    }
  }

  static List<PlaceSearchResult> _mergeAndDeduplicate({
    required PlaceSearchResult? coordinateMatch,
    required List<PlaceSearchResult> favoriteMatches,
    required List<PlaceSearchResult> onlineResults,
    double? nearLat,
    double? nearLon,
  }) {
    final merged = <PlaceSearchResult>[];

    if (coordinateMatch != null) {
      merged.add(
        _ensureDistance(coordinateMatch, nearLat: nearLat, nearLon: nearLon),
      );
    }

    for (final fav in favoriteMatches) {
      merged.add(_ensureDistance(fav, nearLat: nearLat, nearLon: nearLon));
    }

    for (final rawOnline in onlineResults) {
      final candidate = _ensureDistance(
        rawOnline,
        nearLat: nearLat,
        nearLon: nearLon,
      );
      final isDuplicate = merged.any((existing) {
        if (existing.source == PlaceSearchSource.coordinate) {
          return existing.normalizedName.isNotEmpty &&
              existing.normalizedName == candidate.normalizedName &&
              existing.distanceTo(candidate) <= 25.0;
        }
        return candidate.isNearDuplicateOf(existing);
      });
      if (!isDuplicate) {
        merged.add(candidate);
      }
    }

    return List<PlaceSearchResult>.unmodifiable(merged);
  }

  static PlaceSearchResult _ensureDistance(
    PlaceSearchResult item, {
    double? nearLat,
    double? nearLon,
  }) {
    if (item.distanceMeters != null || nearLat == null || nearLon == null) {
      return item;
    }
    final wgs = item.wgs84Coords;
    final distance = _computeDistance(nearLat, nearLon, wgs[0], wgs[1]);
    return distance == null ? item : item.copyWith(distanceMeters: distance);
  }

  static void _throwIfCancelled(CancelToken? cancelToken) {
    if (cancelToken != null && cancelToken.isCancelled) {
      throw cancelToken.cancelError ??
          DioException.requestCancelled(
            requestOptions: RequestOptions(path: ''),
            reason: 'Place search cancelled',
          );
    }
  }

  static dynamic _decodeJsonIfNeeded(dynamic data) {
    if (data is String) {
      try {
        return jsonDecode(data);
      } catch (_) {
        return null;
      }
    }
    return data;
  }

  static String _formatNominatimAddress(
    dynamic rawAddress, {
    required String name,
    required String displayName,
  }) {
    final normalizedTitle = PlaceSearchResult.normalizeName(name);
    if (rawAddress is Map) {
      final addr = Map<String, dynamic>.from(rawAddress);
      final candidates = <String>[
        _readTrimmedString(addr['state']),
        _readTrimmedString(addr['province']),
        _firstNonEmpty([
          _readTrimmedString(addr['city']),
          _readTrimmedString(addr['municipality']),
          _readTrimmedString(addr['town']),
          _readTrimmedString(addr['village']),
        ]),
        _firstNonEmpty([
          _readTrimmedString(addr['city_district']),
          _readTrimmedString(addr['district']),
          _readTrimmedString(addr['county']),
          _readTrimmedString(addr['suburb']),
        ]),
        _joinNonEmpty([
          _firstNonEmpty([
            _readTrimmedString(addr['road']),
            _readTrimmedString(addr['pedestrian']),
            _readTrimmedString(addr['neighbourhood']),
          ]),
          _readTrimmedString(addr['house_number']),
        ], separator: ' '),
      ];

      final parts = _dedupeAddressParts(candidates, skipName: normalizedTitle);
      if (parts.isNotEmpty) {
        return parts.join(' · ');
      }
      final country = _readTrimmedString(addr['country']);
      if (country.isNotEmpty &&
          PlaceSearchResult.normalizeName(country) != normalizedTitle) {
        return country;
      }
    }

    if (displayName.isNotEmpty) {
      final segments = displayName
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (segments.length > 1 &&
          PlaceSearchResult.normalizeName(segments.first) == normalizedTitle) {
        segments.removeAt(0);
      }
      if (segments.isNotEmpty) {
        return segments.join(', ');
      }
    }

    return '';
  }

  static String _formatPhotonAddress(
    Map<String, dynamic> props, {
    required String name,
    required String streetLine,
  }) {
    final normalizedTitle = PlaceSearchResult.normalizeName(name);
    final candidates = <String>[
      _readTrimmedString(props['state']),
      _readTrimmedString(props['city']),
      _firstNonEmpty([
        _readTrimmedString(props['district']),
        _readTrimmedString(props['county']),
        _readTrimmedString(props['locality']),
      ]),
      streetLine,
    ];

    final parts = _dedupeAddressParts(candidates, skipName: normalizedTitle);
    if (parts.isNotEmpty) {
      return parts.join(' · ');
    }

    final country = _readTrimmedString(props['country']);
    if (country.isNotEmpty &&
        PlaceSearchResult.normalizeName(country) != normalizedTitle) {
      return country;
    }
    return '';
  }

  static List<String> _dedupeAddressParts(
    List<String> candidates, {
    required String skipName,
  }) {
    final parts = <String>[];
    for (final raw in candidates) {
      final text = raw.trim();
      if (text.isEmpty) continue;
      final normalized = PlaceSearchResult.normalizeName(text);
      if (normalized.isEmpty || normalized == skipName) continue;
      if (parts.any((existing) => existing == text || existing.contains(text))) {
        continue;
      }
      parts.add(text);
    }
    return parts;
  }

  static String _readTrimmedString(dynamic value) {
    return value is String ? value.trim() : '';
  }

  static String _firstNonEmpty(List<String> values) {
    for (final value in values) {
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  static String _joinNonEmpty(List<String> values, {String separator = ' '}) {
    return values.where((v) => v.isNotEmpty).join(separator);
  }

  static double? _parseFiniteDouble(dynamic value) {
    if (value is num) {
      final parsed = value.toDouble();
      return parsed.isFinite ? parsed : null;
    }
    if (value is String) {
      final parsed = double.tryParse(value.trim());
      if (parsed != null && parsed.isFinite) {
        return parsed;
      }
    }
    return null;
  }

  static bool _isValidLatLon(double lat, double lon) {
    return lat.isFinite &&
        lon.isFinite &&
        lat >= -90.0 &&
        lat <= 90.0 &&
        lon >= -180.0 &&
        lon <= 180.0;
  }

  static bool _isValidCoordinate(double? lat, double? lon) {
    return lat != null && lon != null && _isValidLatLon(lat, lon);
  }

  static double? _computeDistance(
    double? nearLat,
    double? nearLon,
    double targetLat,
    double targetLon,
  ) {
    if (nearLat == null ||
        nearLon == null ||
        !_isValidLatLon(nearLat, nearLon) ||
        !_isValidLatLon(targetLat, targetLon)) {
      return null;
    }
    return CoordTransform.distanceMeters(
      nearLat,
      nearLon,
      targetLat,
      targetLon,
    );
  }
}

class _ScoredFavorite {
  final SavedLocation fav;
  final PlaceSearchResult result;
  final int rank;

  const _ScoredFavorite({
    required this.fav,
    required this.result,
    required this.rank,
  });
}

class _ProviderAttempt {
  final bool succeeded;
  final List<PlaceSearchResult> results;

  const _ProviderAttempt({
    required this.succeeded,
    this.results = const <PlaceSearchResult>[],
  });
}
