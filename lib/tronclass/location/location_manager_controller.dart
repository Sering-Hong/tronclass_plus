import 'dart:async';

import 'package:get/get.dart';
import 'package:tronclass/tronclass/location/device_location_service.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/tronclass/location/location_storage.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';
import 'package:tronclass/utils/coord_transform.dart';

/// 签到定位配置与常用收藏位置的全局状态控制器
class LocationManagerController extends GetxController {
  final LocationStorage _storage;
  final Future<DeviceLocationOutcome> Function({bool includeAddress})
  _locationFetcher;

  final RxList<SavedLocation> favorites = <SavedLocation>[].obs;
  final Rx<ActiveLocationConfig> config = const ActiveLocationConfig().obs;
  final RxBool isLocating = false.obs;
  final RxString lastError = ''.obs;

  LocationManagerController({
    LocationStorage? storage,
    Future<DeviceLocationOutcome> Function({bool includeAddress})?
    locationFetcher,
  }) : _storage = storage ?? LocationStorage(),
       _locationFetcher =
           locationFetcher ??
           (({bool includeAddress = true}) =>
               DeviceLocationService.getCurrentLocation(
                 includeAddress: includeAddress,
               )) {
    reload();
  }

  static LocationManagerController ensure() {
    if (Get.isRegistered<LocationManagerController>()) {
      return Get.find<LocationManagerController>();
    }
    return Get.put(LocationManagerController(), permanent: true);
  }

  LocationMode get mode => config.value.mode;

  bool get quickAutoRollcall => config.value.quickAutoRollcall;

  Future<void> setQuickAutoRollcall(bool enabled) async {
    if (config.value.quickAutoRollcall == enabled) return;
    final next = config.value.copyWith(quickAutoRollcall: enabled);
    config.value = next;
    await _storage.saveConfig(next);
  }

  SavedLocation? get selectedFavorite {
    final id = config.value.selectedFavoriteId;
    if (id == null || id.isEmpty) return null;
    for (final item in favorites) {
      if (item.id == id) return item;
    }
    return null;
  }

  SavedLocation? get presetLocation =>
      selectedFavorite ?? config.value.customLocation;

  SavedLocation? get activeLocation {
    switch (mode) {
      case LocationMode.preset:
        return presetLocation;
      case LocationMode.currentGps:
        return config.value.lastRealLocation;
      case LocationMode.pickOnRollcall:
        return null;
    }
  }

  bool get isCurrentCustomFavorited {
    final target = presetLocation;
    if (target == null) return false;
    if (favorites.any((item) => item.id == target.id)) {
      return true;
    }
    return findNearbyFavorite(
          target.latitude,
          target.longitude,
          crs: target.crs,
        ) !=
        null;
  }

  String get modeLabel {
    switch (mode) {
      case LocationMode.currentGps:
        return '当前位置';
      case LocationMode.preset:
        if (selectedFavorite != null) return '收藏定位';
        if (config.value.customLocation != null) return '自定义定位';
        return '点名时选点';
      case LocationMode.pickOnRollcall:
        return '点名时选点';
    }
  }

  String get summaryTitle {
    switch (mode) {
      case LocationMode.currentGps:
        return '当前位置（实时定位）';
      case LocationMode.preset:
        final preset = presetLocation;
        if (preset != null) {
          return preset.name.isNotEmpty ? preset.name : modeLabel;
        }
        return '点名时手动选点';
      case LocationMode.pickOnRollcall:
        return '点名时手动选点';
    }
  }

  String get summarySubtitle {
    switch (mode) {
      case LocationMode.currentGps:
        if (isLocating.value) {
          return '正在获取设备定位...';
        }
        final cached = config.value.lastRealLocation;
        if (cached != null) {
          return cached.address.isNotEmpty
              ? cached.address
              : cached.formattedCoords;
        }
        if (lastError.value.isNotEmpty) {
          return lastError.value;
        }
        return '签到时自动获取设备当前位置';
      case LocationMode.preset:
        final preset = presetLocation;
        if (preset != null) {
          return preset.address.isNotEmpty
              ? preset.address
              : preset.formattedCoords;
        }
        return '尚未选择固定位置，签到时将在地图上选点';
      case LocationMode.pickOnRollcall:
        return '每次雷达签到时打开地图手动选择位置';
    }
  }

  /// 从本地存储重新加载收藏和配置，并清理失效引用
  void reload() {
    final loadedFavorites = _storage.loadFavorites();
    var loadedConfig = _storage.loadConfig();
    var needsSaveConfig = false;

    final favId = loadedConfig.selectedFavoriteId;
    if (favId != null && !loadedFavorites.any((item) => item.id == favId)) {
      loadedConfig = loadedConfig.copyWith(clearSelectedFavoriteId: true);
      needsSaveConfig = true;
    }

    if (loadedConfig.mode == LocationMode.preset &&
        loadedConfig.selectedFavoriteId == null &&
        loadedConfig.customLocation == null) {
      loadedConfig = loadedConfig.copyWith(mode: LocationMode.pickOnRollcall);
      needsSaveConfig = true;
    }

    favorites.assignAll(loadedFavorites);
    config.value = loadedConfig;

    if (needsSaveConfig) {
      unawaited(_storage.saveConfig(loadedConfig));
    }
  }

  /// 切换为“当前位置”模式，可选立即刷新一次设备 GPS
  Future<DeviceLocationOutcome> useCurrentGps({bool fetchNow = true}) async {
    lastError.value = '';
    final next = config.value.copyWith(mode: LocationMode.currentGps);
    config.value = next;
    await _storage.saveConfig(next);

    if (!fetchNow) {
      final cached = config.value.lastRealLocation;
      if (cached != null) {
        return DeviceLocationOutcome.success(cached);
      }
      return const DeviceLocationOutcome(message: '已切换为当前位置模式');
    }
    return refreshCurrentGps();
  }

  Future<DeviceLocationOutcome>? _inflightLocateFuture;

  /// 刷新设备实时 GPS，并缓存到本地配置（并发调用复用进行中的请求，避免误报失败提示）
  Future<DeviceLocationOutcome> refreshCurrentGps() {
    final inflight = _inflightLocateFuture;
    if (inflight != null) {
      return inflight;
    }

    final future = _runRefreshCurrentGps();
    _inflightLocateFuture = future;
    future.whenComplete(() {
      if (identical(_inflightLocateFuture, future)) {
        _inflightLocateFuture = null;
      }
    });
    return future;
  }

  Future<DeviceLocationOutcome> _runRefreshCurrentGps() async {
    isLocating.value = true;
    lastError.value = '';
    try {
      final outcome = await _locationFetcher(includeAddress: true);
      if (outcome.isSuccess && outcome.location != null) {
        final next = config.value.copyWith(lastRealLocation: outcome.location);
        config.value = next;
        await _storage.saveConfig(next);
        lastError.value = '';
      } else {
        lastError.value = outcome.message;
      }
      return outcome;
    } catch (_) {
      const outcome = DeviceLocationOutcome.failure(
        errorType: DeviceLocationErrorType.unknown,
        message: '获取当前位置失败，请稍后重试',
      );
      lastError.value = outcome.message;
      return outcome;
    } finally {
      isLocating.value = false;
    }
  }

  /// 选用某个已收藏的位置作为当前生效位置
  Future<void> selectFavorite(String id) async {
    if (!favorites.any((item) => item.id == id)) return;
    lastError.value = '';
    final next = config.value.copyWith(
      mode: LocationMode.preset,
      selectedFavoriteId: id,
    );
    config.value = next;
    await _storage.saveConfig(next);
  }

  /// 设置自定义固定位置作为当前生效位置
  Future<void> setCustomLocation(
    LocationSelectionResult selection, {
    String? name,
    String? address,
  }) async {
    _validateCoordinates(selection.latitude, selection.longitude);
    lastError.value = '';
    final now = DateTime.now();
    final rawName = (name ?? selection.name)?.trim();
    final resolvedName = (rawName == null || rawName.isEmpty)
        ? '自定义位置'
        : rawName;
    final resolvedAddress = (address ?? selection.address)?.trim() ?? '';
    final accuracy = (selection.accuracy.isFinite && selection.accuracy > 0)
        ? selection.accuracy.clamp(0.0, 100000.0).toDouble()
        : 30.0;

    final custom = SavedLocation(
      id: 'custom_location',
      name: resolvedName,
      address: resolvedAddress,
      latitude: selection.latitude,
      longitude: selection.longitude,
      accuracy: accuracy,
      crs: selection.crs,
      createdAt: now,
      updatedAt: now,
    );

    final next = config.value.copyWith(
      mode: LocationMode.preset,
      customLocation: custom,
      clearSelectedFavoriteId: true,
    );
    config.value = next;
    await _storage.saveConfig(next);
  }

  /// 切换为“点名时选点”模式
  Future<void> usePickOnRollcall() async {
    lastError.value = '';
    final next = config.value.copyWith(mode: LocationMode.pickOnRollcall);
    config.value = next;
    await _storage.saveConfig(next);
  }

  /// 新增常用收藏位置
  Future<SavedLocation> addFavorite({
    required String name,
    String address = '',
    required double latitude,
    required double longitude,
    double accuracy = 30.0,
    CoordinateSystem crs = CoordinateSystem.wgs84,
    bool isPinned = false,
    bool selectAfterSave = false,
  }) async {
    _validateCoordinates(latitude, longitude);
    final trimmedName = name.trim();
    final finalName = trimmedName.isEmpty ? '未命名位置' : trimmedName;
    final safeAccuracy = (accuracy.isFinite && accuracy > 0)
        ? accuracy.clamp(0.0, 100000.0).toDouble()
        : 30.0;
    final now = DateTime.now();

    final item = SavedLocation(
      id: _storage.generateId(),
      name: finalName,
      address: address.trim(),
      latitude: latitude,
      longitude: longitude,
      accuracy: safeAccuracy,
      crs: crs,
      isPinned: isPinned,
      createdAt: now,
      updatedAt: now,
    );

    final nextList = LocationStorage.sortFavorites([...favorites, item]);
    favorites.assignAll(nextList);
    await _storage.saveFavorites(nextList);

    if (selectAfterSave) {
      await selectFavorite(item.id);
    }
    return item;
  }

  /// 新增或按归一化名称/近距同名去重更新常用收藏位置。
  ///
  /// - 优先按归一化名称匹配已有收藏；
  /// - 其次在 [dedupDistanceMeters]（默认 35m）内匹配去括号后同名收藏；
  /// - 若已存在，保留其 `id`、`isPinned`、`createdAt` 与原有排序位置（`updatedAt`）；
  /// - 可选在保存后直接切换为当前生效定位（[selectAfterSave]）。
  Future<SavedLocation> upsertFavoriteLocation({
    required String name,
    String address = '',
    required double latitude,
    required double longitude,
    double accuracy = 30.0,
    CoordinateSystem crs = CoordinateSystem.wgs84,
    bool selectAfterSave = false,
    double dedupDistanceMeters = 35.0,
  }) async {
    _validateCoordinates(latitude, longitude);
    final trimmedName = name.trim();
    final finalName = trimmedName.isEmpty ? '未命名位置' : trimmedName;
    final trimmedAddress = address.trim();
    final safeAccuracy = (accuracy.isFinite && accuracy > 0)
        ? accuracy.clamp(0.0, 100000.0).toDouble()
        : 30.0;

    final existing = findMatchingFavorite(
      finalName,
      latitude: latitude,
      longitude: longitude,
      crs: crs,
      thresholdMeters: dedupDistanceMeters,
    );

    if (existing != null) {
      final index = favorites.indexWhere((item) => item.id == existing.id);
      if (index != -1) {
        final merged = existing.copyWith(
          name: finalName,
          address: trimmedAddress.isNotEmpty
              ? trimmedAddress
              : existing.address,
          latitude: latitude,
          longitude: longitude,
          accuracy: safeAccuracy,
          crs: crs,
          // 保留原有 isPinned / createdAt / updatedAt，维持用户原有的置顶与列表顺序
          isPinned: existing.isPinned,
          createdAt: existing.createdAt,
          updatedAt: existing.updatedAt,
        );
        final nextList = List<SavedLocation>.from(favorites);
        nextList[index] = merged;
        final sorted = LocationStorage.sortFavorites(nextList);
        favorites.assignAll(sorted);
        await _storage.saveFavorites(sorted);
        if (selectAfterSave) {
          await selectFavorite(merged.id);
        }
        return merged;
      }
    }

    return addFavorite(
      name: finalName,
      address: trimmedAddress,
      latitude: latitude,
      longitude: longitude,
      accuracy: safeAccuracy,
      crs: crs,
      selectAfterSave: selectAfterSave,
    );
  }

  /// 按归一化名称或「指定距离内 + 去括号同名」查找已有收藏位置。
  SavedLocation? findMatchingFavorite(
    String name, {
    double? latitude,
    double? longitude,
    CoordinateSystem crs = CoordinateSystem.wgs84,
    double thresholdMeters = 35.0,
  }) {
    final targetNorm = normalizeLocationName(name);
    if (targetNorm.isEmpty) return null;

    for (final item in favorites) {
      if (normalizeLocationName(item.name) == targetNorm) {
        return item;
      }
    }

    if (latitude != null &&
        longitude != null &&
        CoordTransform.isValidCoordinate(latitude, longitude) &&
        thresholdMeters >= 0) {
      final targetBase = normalizeLocationBaseName(name);
      if (targetBase.isEmpty) return null;
      final targetWgs = CoordTransform.toWgs84(latitude, longitude, crs);
      SavedLocation? closest;
      var bestDistance = double.infinity;
      for (final item in favorites) {
        if (normalizeLocationBaseName(item.name) != targetBase) continue;
        final itemWgs = item.wgs84Coords;
        final distance = CoordTransform.distanceMeters(
          targetWgs[0],
          targetWgs[1],
          itemWgs[0],
          itemWgs[1],
        );
        if (distance <= thresholdMeters && distance < bestDistance) {
          bestDistance = distance;
          closest = item;
        }
      }
      if (closest != null) return closest;
    }

    return null;
  }

  /// 更新已有收藏位置
  Future<void> updateFavorite(SavedLocation updated) async {
    _validateCoordinates(updated.latitude, updated.longitude);
    final index = favorites.indexWhere((item) => item.id == updated.id);
    if (index == -1) return;

    final trimmedName = updated.name.trim();
    final normalized = updated.copyWith(
      name: trimmedName.isEmpty ? '未命名位置' : trimmedName,
      address: updated.address.trim(),
      accuracy: (updated.accuracy.isFinite && updated.accuracy > 0)
          ? updated.accuracy.clamp(0.0, 100000.0).toDouble()
          : 30.0,
      updatedAt: DateTime.now(),
    );

    final nextList = List<SavedLocation>.from(favorites);
    nextList[index] = normalized;
    final sorted = LocationStorage.sortFavorites(nextList);
    favorites.assignAll(sorted);
    await _storage.saveFavorites(sorted);
  }

  /// 删除收藏位置；若当前正选中该收藏则自动回退
  Future<void> deleteFavorite(String id) async {
    final index = favorites.indexWhere((item) => item.id == id);
    if (index == -1) return;

    final nextList = List<SavedLocation>.from(favorites)..removeAt(index);
    favorites.assignAll(nextList);
    await _storage.saveFavorites(nextList);

    if (config.value.selectedFavoriteId == id) {
      var nextConfig = config.value.copyWith(clearSelectedFavoriteId: true);
      if (nextConfig.customLocation == null &&
          nextConfig.mode == LocationMode.preset) {
        nextConfig = nextConfig.copyWith(mode: LocationMode.pickOnRollcall);
      }
      config.value = nextConfig;
      await _storage.saveConfig(nextConfig);
    }
  }

  /// 切换收藏置顶状态
  Future<void> togglePin(String id) async {
    final index = favorites.indexWhere((item) => item.id == id);
    if (index == -1) return;

    final existing = favorites[index];
    final nextList = List<SavedLocation>.from(favorites);
    nextList[index] = existing.copyWith(
      isPinned: !existing.isPinned,
      updatedAt: DateTime.now(),
    );
    final sorted = LocationStorage.sortFavorites(nextList);
    favorites.assignAll(sorted);
    await _storage.saveFavorites(sorted);
  }

  /// 在指定半径（米）内查找最近的收藏位置，统一在 WGS-84 下比对距离
  SavedLocation? findNearbyFavorite(
    double lat,
    double lon, {
    CoordinateSystem crs = CoordinateSystem.wgs84,
    double thresholdMeters = 20.0,
  }) {
    if (!CoordTransform.isValidCoordinate(lat, lon) || thresholdMeters < 0) {
      return null;
    }
    final targetWgs = CoordTransform.toWgs84(lat, lon, crs);
    SavedLocation? closest;
    double bestDistance = double.infinity;

    for (final item in favorites) {
      final itemWgs = item.wgs84Coords;
      final distance = CoordTransform.distanceMeters(
        targetWgs[0],
        targetWgs[1],
        itemWgs[0],
        itemWgs[1],
      );
      if (distance <= thresholdMeters && distance < bestDistance) {
        bestDistance = distance;
        closest = item;
      }
    }
    return closest;
  }

  /// 雷达签到发起前解析本次应使用的定位；返回 null 表示需要走地图手动选点
  Future<LocationSelectionResult?> resolveForRollcall() async {
    switch (mode) {
      case LocationMode.preset:
        return presetLocation?.toSelectionResult();
      case LocationMode.currentGps:
        final outcome = await refreshCurrentGps();
        if (outcome.isSuccess && outcome.location != null) {
          return outcome.location!.toSelectionResult();
        }
        return null;
      case LocationMode.pickOnRollcall:
        return null;
    }
  }

  void _validateCoordinates(double latitude, double longitude) {
    if (!latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90.0 ||
        latitude > 90.0 ||
        longitude < -180.0 ||
        longitude > 180.0) {
      throw ArgumentError('无效的经纬度坐标: ($latitude, $longitude)');
    }
  }
}
