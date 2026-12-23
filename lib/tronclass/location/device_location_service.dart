import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';
import 'package:tronclass/utils/coord_transform.dart';

/// 设备定位错误分类
enum DeviceLocationErrorType {
  serviceDisabled,
  permissionDenied,
  permissionDeniedForever,
  timeout,
  unsupported,
  unknown,
}

/// 单次设备定位结果
class DeviceLocationOutcome {
  final SavedLocation? location;
  final DeviceLocationErrorType? errorType;
  final String message;

  const DeviceLocationOutcome({
    this.location,
    this.errorType,
    required this.message,
  });

  const DeviceLocationOutcome.success(
    SavedLocation this.location, {
    this.message = '已获取当前位置',
  }) : errorType = null;

  const DeviceLocationOutcome.failure({
    required DeviceLocationErrorType this.errorType,
    required this.message,
  }) : location = null;

  bool get isSuccess => location != null && errorType == null;
}

/// 封装系统 GPS 定位、逆地理编码与系统设置跳转
class DeviceLocationService {
  DeviceLocationService._();

  static Future<DeviceLocationOutcome> getCurrentLocation({
    bool includeAddress = true,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        return const DeviceLocationOutcome.failure(
          errorType: DeviceLocationErrorType.serviceDisabled,
          message: '请先开启系统定位服务',
        );
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        return const DeviceLocationOutcome.failure(
          errorType: DeviceLocationErrorType.permissionDeniedForever,
          message: '定位权限已被永久拒绝，请前往系统设置开启',
        );
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.unableToDetermine) {
        return const DeviceLocationOutcome.failure(
          errorType: DeviceLocationErrorType.permissionDenied,
          message: '未获得定位权限，请允许访问位置信息',
        );
      }

      Position? position;
      try {
        position = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
        ).timeout(timeout);
      } on TimeoutException {
        // 室内 GPS 搜星慢时回退到系统最近一次缓存定位
        try {
          position = await Geolocator.getLastKnownPosition();
        } on MissingPluginException {
          rethrow;
        } on UnsupportedError {
          rethrow;
        } catch (_) {
          position = null;
        }
        if (position == null) {
          return const DeviceLocationOutcome.failure(
            errorType: DeviceLocationErrorType.timeout,
            message: '定位超时，请移至开阔处重试或手动选点',
          );
        }
      }

      if (!CoordTransform.isValidCoordinate(
        position.latitude,
        position.longitude,
        rejectNullIsland: true,
      )) {
        return const DeviceLocationOutcome.failure(
          errorType: DeviceLocationErrorType.unknown,
          message: '获取到的定位坐标无效，请稍后重试或手动选点',
        );
      }

      var address = '';
      if (includeAddress) {
        try {
          address = await reverseGeocode(
            position.latitude,
            position.longitude,
            crs: CoordinateSystem.wgs84,
            fallbackToCoords: false,
          ).timeout(const Duration(seconds: 4));
        } catch (_) {
          address = '';
        }
      }

      final accuracy = (position.accuracy.isFinite && position.accuracy > 0)
          ? position.accuracy.clamp(0.0, 100000.0).toDouble()
          : 30.0;
      final now = DateTime.now();
      final location = SavedLocation(
        id: 'current_gps',
        name: '当前位置',
        address: address,
        latitude: position.latitude,
        longitude: position.longitude,
        accuracy: accuracy,
        crs: CoordinateSystem.wgs84,
        createdAt: now,
        updatedAt: now,
      );
      return DeviceLocationOutcome.success(location);
    } on MissingPluginException {
      return const DeviceLocationOutcome.failure(
        errorType: DeviceLocationErrorType.unsupported,
        message: '当前平台不支持系统定位，请手动选点',
      );
    } on UnsupportedError {
      return const DeviceLocationOutcome.failure(
        errorType: DeviceLocationErrorType.unsupported,
        message: '当前平台不支持系统定位，请手动选点',
      );
    } on LocationServiceDisabledException {
      return const DeviceLocationOutcome.failure(
        errorType: DeviceLocationErrorType.serviceDisabled,
        message: '请先开启系统定位服务',
      );
    } on PermissionDeniedException {
      return const DeviceLocationOutcome.failure(
        errorType: DeviceLocationErrorType.permissionDenied,
        message: '未获得定位权限，请允许访问位置信息',
      );
    } catch (_) {
      return const DeviceLocationOutcome.failure(
        errorType: DeviceLocationErrorType.unknown,
        message: '获取当前位置失败，请稍后重试',
      );
    }
  }

  /// 将坐标逆地理编码为可读中文地址；失败或为空时按 [fallbackToCoords] 决定返回经纬度或空字符串
  static Future<String> reverseGeocode(
    double lat,
    double lon, {
    CoordinateSystem crs = CoordinateSystem.wgs84,
    bool fallbackToCoords = true,
  }) async {
    final fallback = fallbackToCoords
        ? '${lat.toStringAsFixed(6)}, ${lon.toStringAsFixed(6)}'
        : '';
    try {
      final wgs = CoordTransform.toWgs84(lat, lon, crs);
      final placemarks = await placemarkFromCoordinates(wgs[0], wgs[1]);
      if (placemarks.isEmpty) {
        return fallback;
      }

      final place = placemarks.first;
      final thoroughfare = place.thoroughfare?.trim();
      final streetOrThoroughfare =
          (thoroughfare != null && thoroughfare.isNotEmpty)
          ? thoroughfare
          : place.street;

      final candidates = <String?>[
        place.administrativeArea,
        place.locality,
        place.subLocality,
        streetOrThoroughfare,
        place.name,
      ];

      final parts = <String>[];
      for (final raw in candidates) {
        final text = raw?.trim() ?? '';
        if (text.isEmpty) continue;
        if (parts.any(
          (existing) => existing == text || existing.contains(text),
        )) {
          continue;
        }
        // 部分平台会在 name 字段返回完整拼接地址，避免重复出现
        if (parts.length >= 2 &&
            parts.every((existing) => text.contains(existing))) {
          continue;
        }
        parts.add(text);
      }

      return parts.isEmpty ? fallback : parts.join(' · ');
    } catch (_) {
      return fallback;
    }
  }

  static bool get _isMobilePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static Future<bool> openLocationSettings() async {
    if (!_isMobilePlatform) return false;
    try {
      return await Geolocator.openLocationSettings();
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openSystemAppSettings() async {
    if (!_isMobilePlatform) return false;
    try {
      return await openAppSettings();
    } catch (_) {
      return false;
    }
  }
}
