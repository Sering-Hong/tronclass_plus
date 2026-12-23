import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:tronclass/data/changke_client.dart';
import 'package:tronclass/data/service/tronclass.dart';
import 'package:tronclass/routes.dart';
import 'package:tronclass/tronclass/common.dart';
import 'package:tronclass/tronclass/location/device_location_service.dart';
import 'package:tronclass/tronclass/location/location_manager_controller.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/utils/coord_transform.dart';

import 'location_selection.dart';

enum RadarRollcallState {
  radar, // 雷达扫描状态
  success, // 成功状态
  failure, // 失败状态
}

class RadarRollcallsController extends GetxController {
  final int rollcallId;
  final LocationManagerController locationManager =
      LocationManagerController.ensure();

  var currentState = RadarRollcallState.radar.obs;
  var isScanning = false.obs;
  var isLocating = false.obs;
  var successMessage = ''.obs;
  var errorMessage = ''.obs;
  var usedLocationLabel = ''.obs;
  var signedAtText = ''.obs;

  bool get isBusy =>
      isScanning.value || isLocating.value || locationManager.isLocating.value;

  RadarRollcallsController({required this.rollcallId});

  /// 按当前生效的定位模式发起雷达签到。
  /// 若当前为实时 GPS 模式且定位失败，返回对应的 [DeviceLocationOutcome] 供页面提示处理。
  Future<DeviceLocationOutcome?> startRollcall() async {
    if (isBusy) return null;

    switch (locationManager.mode) {
      case LocationMode.preset:
        final preset = locationManager.presetLocation;
        if (preset != null) {
          await _handleLocationResult(
            preset.toSelectionResult(),
            label: _resolveSavedLocationLabel(preset),
          );
        } else {
          await openLocationPicker();
        }
        return null;

      case LocationMode.currentGps:
        DeviceLocationOutcome outcome;
        isLocating.value = true;
        try {
          outcome = await locationManager.refreshCurrentGps();
        } finally {
          isLocating.value = false;
        }
        if (outcome.isSuccess && outcome.location != null) {
          final loc = outcome.location!;
          final label = loc.address.trim().isNotEmpty
              ? loc.address.trim()
              : '当前位置';
          await _handleLocationResult(loc.toSelectionResult(), label: label);
          return null;
        }
        return outcome;

      case LocationMode.pickOnRollcall:
        await openLocationPicker();
        return null;
    }
  }

  /// 直接使用预先确认好的位置发起签到，不读取当前定位配置。
  Future<bool> signWithSelection(
    LocationSelectionResult selection, {
    String? label,
  }) async {
    if (isBusy) return false;
    await _handleLocationResult(selection, label: label);
    return currentState.value == RadarRollcallState.success;
  }

  /// 直接使用指定的已保存/收藏位置进行雷达签到。
  Future<void> signWithSavedLocation(
    SavedLocation location, {
    bool selectAsActive = false,
  }) async {
    if (isScanning.value || isLocating.value) return;
    if (selectAsActive) {
      await locationManager.selectFavorite(location.id);
    }
    await _handleLocationResult(
      location.toSelectionResult(),
      label: _resolveSavedLocationLabel(location),
    );
  }

  bool _isOpeningPicker = false;

  /// 打开地图选择位置，选点完成后立即发起签到。
  Future<void> openLocationPicker() async {
    if (isScanning.value || isLocating.value || _isOpeningPicker) return;
    _isOpeningPicker = true;

    try {
      final initial = locationManager.activeLocation;
      final result = await Get.toNamed(
        AppRoute.mapLocationPickerPage,
        arguments: LocationPickerPageArgs(
          rollcallId: rollcallId,
          mode: LocationPickerMode.signIn,
          initialLatitude: initial?.latitude,
          initialLongitude: initial?.longitude,
          initialCrs: initial?.crs ?? CoordinateSystem.wgs84,
        ),
      );

      if (result != null) {
        LocationSelectionResult? parsed;
        if (result is LocationSelectionResult) {
          parsed = result;
        } else if (result is Map<String, dynamic>) {
          parsed = LocationSelectionResult.fromMap(result);
        } else if (result is Map) {
          parsed = LocationSelectionResult.fromMap(
            Map<String, dynamic>.from(result),
          );
        }

        if (parsed != null) {
          await _handleLocationResult(
            parsed,
            label: _resolveSelectionLabel(parsed),
          );
        }
      }
    } catch (e) {
      debugPrint('Error opening location picker: $e');
      errorMessage.value = getMappingMessage('failed');
      currentState.value = RadarRollcallState.failure;
    } finally {
      _isOpeningPicker = false;
    }
  }

  Future<void> _handleLocationResult(
    LocationSelectionResult selection, {
    String? label,
  }) async {
    // 统一转换为 GCJ-02：WGS-84 仅转换一次，GCJ-02 原样透传，避免重复偏移。
    final gcj = CoordTransform.toGcj02(
      selection.latitude,
      selection.longitude,
      selection.crs,
    );
    final resolvedLabel = (label != null && label.trim().isNotEmpty)
        ? label.trim()
        : _resolveSelectionLabel(selection);

    await _performRollcallWithLocation(
      latitude: gcj[0],
      longitude: gcj[1],
      accuracy: selection.accuracy,
      locationLabel: resolvedLabel,
    );
  }

  /// 使用转换后的 GCJ-02 位置发起雷达签到请求。
  Future<void> _performRollcallWithLocation({
    required double latitude,
    required double longitude,
    required double accuracy,
    required String locationLabel,
  }) async {
    if (isScanning.value) return;

    if (currentState.value != RadarRollcallState.radar) {
      currentState.value = RadarRollcallState.radar;
      errorMessage.value = '';
    }
    isScanning.value = true;

    try {
      // 设备号跟着账号走，同一个账号每次签到都是同一台设备
      final deviceId = ChangkeClient.instance.deviceId;

      final response = await TronClassService.signRadar(
        ChangkeClient.instance.dio,
        rollcallId: rollcallId.toString(),
        deviceId: deviceId,
        latitude: latitude,
        longitude: longitude,
        accuracy: accuracy,
      );

      final responseData = response.data;
      final responseMap = responseData is Map ? responseData : null;
      final String? status = responseMap?['status']?.toString();
      final bool isSuccessful =
          response.statusCode == 200 && status == 'on_call';

      if (isSuccessful) {
        usedLocationLabel.value = locationLabel;
        signedAtText.value = DateTime.now().toString().substring(0, 16);
        successMessage.value = getMappingMessage('success');
        currentState.value = RadarRollcallState.success;
      } else {
        final rawMsg = responseMap?['message']?.toString().trim();
        errorMessage.value = getMappingMessage(
          (rawMsg != null && rawMsg.isNotEmpty) ? rawMsg : 'failed',
        );
        currentState.value = RadarRollcallState.failure;
      }
    } on DioException catch (e) {
      debugPrint('DioException during rollcall: $e');
      errorMessage.value = _extractDioErrorMessage(e);
      currentState.value = RadarRollcallState.failure;
    } catch (e) {
      debugPrint('Error during rollcall: $e');
      errorMessage.value = getMappingMessage('retry');
      currentState.value = RadarRollcallState.failure;
    } finally {
      isScanning.value = false;
    }
  }

  /// 重新开始雷达扫描
  void restartRadar() {
    currentState.value = RadarRollcallState.radar;
    errorMessage.value = '';
    successMessage.value = '';
    usedLocationLabel.value = '';
    signedAtText.value = '';
  }

  String _resolveSavedLocationLabel(SavedLocation location) {
    final name = location.name.trim();
    if (name.isNotEmpty) return name;
    final address = location.address.trim();
    if (address.isNotEmpty) return address;
    return location.formattedCoords;
  }

  String _resolveSelectionLabel(LocationSelectionResult selection) {
    final name = selection.name?.trim();
    if (name != null && name.isNotEmpty) return name;
    final address = selection.address?.trim();
    if (address != null && address.isNotEmpty) return address;
    return '地图选点';
  }

  String _extractDioErrorMessage(DioException e) {
    final data = e.response?.data;
    if (data is Map) {
      final rawMsg = data['message'] ?? data['msg'] ?? data['error'];
      if (rawMsg is String && rawMsg.trim().isNotEmpty) {
        return getMappingMessage(rawMsg.trim());
      }
    } else if (data is String && data.trim().isNotEmpty) {
      final trimmed = data.trim();
      if (trimmed.length <= 120 && !trimmed.startsWith('<')) {
        return getMappingMessage(trimmed);
      }
    }

    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return '请求超时，请检查网络后重试';
      case DioExceptionType.connectionError:
        return '网络请求失败，请检查网络后重试';
      default:
        final statusCode = e.response?.statusCode;
        if (statusCode != null) {
          return '签到失败（HTTP $statusCode），请重试';
        }
        return '网络请求失败，请检查网络后重试';
    }
  }
}
