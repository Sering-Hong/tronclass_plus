import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'package:tronclass/common/toast.dart';
import 'package:tronclass/map/mapkit_config.dart';
import 'package:tronclass/tronclass/location/device_location_service.dart';
import 'package:tronclass/tronclass/location/location_dialogs.dart';
import 'package:tronclass/tronclass/location/location_manager_controller.dart';
import 'package:tronclass/tronclass/location/place_search_service.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';
import 'package:tronclass/utils/coord_transform.dart';

class LocationPickerPage extends StatefulWidget {
  const LocationPickerPage({
    super.key,
    this.args = const LocationPickerPageArgs(),
  });

  final LocationPickerPageArgs args;

  @override
  State<LocationPickerPage> createState() => _LocationPickerPageState();
}

class _LocationPickerPageState extends State<LocationPickerPage> {
  static const LatLng _campusLatLng = LatLng(25.2854, 110.3290);

  late final LocationManagerController _locationController;
  final PlaceSearchService _placeSearchService = PlaceSearchService();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  MapLibreMapController? _mapController;

  LatLng _selectedPosition = _campusLatLng;
  double _selectedAccuracy = 30.0;
  String _selectedName = '';
  String _statusText = '正在获取位置...';
  String _addressText = '';
  String _resolvedAddress = '';
  bool _isLoading = false;
  bool _isGeocoding = false;
  DeviceLocationErrorType? _settingsErrorType;
  bool _mapReady = false;
  double _currentZoom = 16.0;

  Timer? _reverseGeocodeDebounce;
  int _geocodeSeq = 0;
  int _locateSeq = 0;

  // POI 搜索浮层状态
  Timer? _searchDebounce;
  CancelToken? _searchCancelToken;
  int _searchSeq = 0;
  bool _isSearchExpanded = false;
  bool _isSearching = false;
  bool _hasSearched = false;
  List<String> _searchHistory = <String>[];
  List<PlaceSearchResult> _searchResults = const <PlaceSearchResult>[];
  String? _searchWarning;

  /// 样式还没加载完就确定了目标点，等 onStyleLoaded 再挪相机。
  LatLng? _pendingCameraTarget;
  double? _pendingCameraZoom;

  /// 程序主动移动相机后，忽略紧随其后的微小浮点偏移 idle 回调。
  LatLng? _ignoreIdleNearTarget;

  static bool get _isMobilePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  bool get _canOpenSettings =>
      _isMobilePlatform &&
      (_settingsErrorType == DeviceLocationErrorType.permissionDeniedForever ||
          _settingsErrorType == DeviceLocationErrorType.serviceDisabled);

  String get _pageTitle {
    final custom = widget.args.title?.trim();
    if (custom != null && custom.isNotEmpty) return custom;
    switch (widget.args.mode) {
      case LocationPickerMode.signIn:
        return '选择签到位置';
      case LocationPickerMode.pickConfig:
        return '设置签到位置';
      case LocationPickerMode.pickFavorite:
        return '选择收藏位置';
    }
  }

  String get _confirmButtonLabel {
    final custom = widget.args.confirmLabel?.trim();
    if (custom != null && custom.isNotEmpty) return custom;
    switch (widget.args.mode) {
      case LocationPickerMode.pickConfig:
        return '设为当前定位';
      case LocationPickerMode.pickFavorite:
        return '选择此位置';
      case LocationPickerMode.signIn:
        return '确认位置';
    }
  }

  @override
  void initState() {
    super.initState();
    _locationController = LocationManagerController.ensure();
    _searchHistory = _placeSearchService.loadHistory();
    _searchFocusNode.addListener(_onSearchFocusChanged);
    _initStartingPosition();
  }

  @override
  void dispose() {
    _reverseGeocodeDebounce?.cancel();
    _searchDebounce?.cancel();
    _cancelInFlightSearch();
    _placeSearchService.dispose();
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _initStartingPosition() {
    final initLat = widget.args.initialLatitude;
    final initLon = widget.args.initialLongitude;
    final hasValidInitial =
        initLat != null &&
        initLon != null &&
        initLat.isFinite &&
        initLon.isFinite &&
        initLat >= -90.0 &&
        initLat <= 90.0 &&
        initLon >= -180.0 &&
        initLon <= 180.0;

    if (hasValidInitial) {
      final wgs = CoordTransform.toWgs84(
        initLat,
        initLon,
        widget.args.initialCrs,
      );
      final target = LatLng(wgs[0], wgs[1]);
      final initialName = widget.args.initialName?.trim() ?? '';
      final initialAddress = widget.args.initialAddress?.trim() ?? '';
      _selectedPosition = target;
      _pendingCameraTarget = target;
      _isLoading = false;
      _selectedName = initialName;
      _resolvedAddress = initialAddress;
      _addressText = initialAddress;
      if (initialName.isNotEmpty) {
        _searchController.text = initialName;
      }
      _statusText = initialName.isNotEmpty
          ? '已按课表定位到 $initialName，可拖动地图微调'
          : '已定位到初始位置，可拖动地图微调';
      if (initialAddress.isEmpty) {
        _reverseGeocode(target, fromInitState: true);
      }
      return;
    }

    final initialQuery = widget.args.initialQuery?.trim() ?? '';
    if (initialQuery.isNotEmpty) {
      _searchController.text = initialQuery;
    }

    // 没有显式初始坐标时，先用当前生效定位或最近一次缓存定位作为初始视角，再尝试 GPS 定位
    final fallbackLoc =
        _locationController.activeLocation ??
        _locationController.config.value.lastRealLocation;
    if (fallbackLoc != null) {
      final wgs = fallbackLoc.wgs84Coords;
      _selectedPosition = LatLng(wgs[0], wgs[1]);
      _selectedAccuracy = fallbackLoc.accuracy;
      if (fallbackLoc.address.isNotEmpty) {
        _resolvedAddress = fallbackLoc.address;
        _addressText = fallbackLoc.address;
      }
    } else {
      _selectedPosition = _campusLatLng;
    }

    _locateCurrent(isStartup: true);
  }

  // ==================== POI 搜索逻辑 ====================

  void _onSearchFocusChanged() {
    if (_searchFocusNode.hasFocus && !_isSearchExpanded && mounted) {
      setState(() {
        _isSearchExpanded = true;
        _searchHistory = _placeSearchService.loadHistory();
      });
    }
  }

  void _cancelInFlightSearch() {
    final token = _searchCancelToken;
    _searchCancelToken = null;
    if (token != null && !token.isCancelled) {
      token.cancel('Superseded by new place search');
    }
  }

  void _onSearchChanged(String raw) {
    _searchDebounce?.cancel();
    final query = raw.trim();
    if (query.isEmpty) {
      _cancelInFlightSearch();
      _searchSeq++;
      setState(() {
        _isSearchExpanded = true;
        _isSearching = false;
        _hasSearched = false;
        _searchResults = const <PlaceSearchResult>[];
        _searchWarning = null;
        _searchHistory = _placeSearchService.loadHistory();
      });
      return;
    }

    setState(() {
      _isSearchExpanded = true;
      _hasSearched = false;
      _searchWarning = null;
    });

    _searchDebounce = Timer(const Duration(milliseconds: 400), () {
      _executeSearch(query);
    });
  }

  void _onSearchSubmitted(String raw) {
    _searchDebounce?.cancel();
    final query = raw.trim();
    if (query.isEmpty) return;
    _executeSearch(query);
  }

  Future<void> _executeSearch(String rawQuery) async {
    final query = rawQuery.trim();
    if (query.isEmpty) return;

    _searchDebounce?.cancel();
    _cancelInFlightSearch();

    final cancelToken = CancelToken();
    _searchCancelToken = cancelToken;
    final seq = ++_searchSeq;

    if (mounted) {
      setState(() {
        _isSearchExpanded = true;
        _isSearching = true;
        _searchWarning = null;
      });
    }

    try {
      final outcome = await _placeSearchService.search(
        query,
        favorites: _locationController.favorites.toList(),
        nearLat: _selectedPosition.latitude,
        nearLon: _selectedPosition.longitude,
        cancelToken: cancelToken,
      );
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _isSearching = false;
        _hasSearched = true;
        _searchResults = outcome.results;
        _searchWarning = outcome.warningMessage;
      });
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _isSearching = false;
        _hasSearched = true;
        _searchResults = const <PlaceSearchResult>[];
        _searchWarning = '搜索请求失败，请检查网络或直接输入经纬度';
      });
    } catch (_) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _isSearching = false;
        _hasSearched = true;
        _searchResults = const <PlaceSearchResult>[];
        _searchWarning = '搜索出现异常，请稍后重试';
      });
    }
  }

  void _clearSearchInput() {
    _searchDebounce?.cancel();
    _cancelInFlightSearch();
    _searchSeq++;
    _searchController.clear();
    setState(() {
      _isSearching = false;
      _hasSearched = false;
      _searchResults = const <PlaceSearchResult>[];
      _searchWarning = null;
      _searchHistory = _placeSearchService.loadHistory();
    });
    if (_isSearchExpanded && !_searchFocusNode.hasFocus) {
      _searchFocusNode.requestFocus();
    }
  }

  void _dismissSearchOverlay() {
    _searchDebounce?.cancel();
    _searchFocusNode.unfocus();
    if (_isSearchExpanded) {
      setState(() {
        _isSearchExpanded = false;
      });
    }
  }

  void _applyHistoryQuery(String query) {
    _searchController.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    _executeSearch(query);
  }

  Future<void> _removeHistoryItem(String query) async {
    await _placeSearchService.removeHistory(query);
    if (!mounted) return;
    setState(() {
      _searchHistory = _placeSearchService.loadHistory();
    });
  }

  Future<void> _clearSearchHistory() async {
    await _placeSearchService.clearHistory();
    if (!mounted) return;
    setState(() {
      _searchHistory = <String>[];
    });
  }

  Future<void> _recordSearchHistory(String query) async {
    await _placeSearchService.addHistory(query);
    if (!mounted) return;
    setState(() {
      _searchHistory = _placeSearchService.loadHistory();
    });
  }

  void _selectSearchResult(PlaceSearchResult result) {
    _searchDebounce?.cancel();
    _cancelInFlightSearch();
    _searchSeq++;
    _searchFocusNode.unfocus();

    if (result.source != PlaceSearchSource.coordinate) {
      unawaited(_recordSearchHistory(result.name));
    }

    _locateSeq++;
    _reverseGeocodeDebounce?.cancel();
    _geocodeSeq++;

    final wgs = result.wgs84Coords;
    final target = LatLng(wgs[0], wgs[1]);
    final targetZoom = _currentZoom < 16.5 ? 16.5 : _currentZoom;

    // 收藏结果尽量沿用收藏条目自身精度
    var nextAccuracy = _selectedAccuracy;
    if (result.source == PlaceSearchSource.favorite &&
        result.favoriteId != null) {
      for (final fav in _locationController.favorites) {
        if (fav.id == result.favoriteId) {
          nextAccuracy = fav.accuracy;
          break;
        }
      }
    }

    final isCoordinateResult = result.source == PlaceSearchSource.coordinate;
    final isNativeFallbackAddress =
        result.source == PlaceSearchSource.nativeGeocoder &&
        result.address.startsWith('系统地理编码');
    final trimmedAddress = result.address.trim();
    final hasReadableAddress =
        !isCoordinateResult &&
        !isNativeFallbackAddress &&
        trimmedAddress.isNotEmpty &&
        trimmedAddress != _formatCoordinateText(target);

    _searchController.value = TextEditingValue(
      text: result.name,
      selection: TextSelection.collapsed(offset: result.name.length),
    );

    setState(() {
      _isSearchExpanded = false;
      _isSearching = false;
      _isLoading = false;
      _isGeocoding = false;
      _currentZoom = targetZoom;
      _selectedPosition = target;
      _selectedAccuracy = nextAccuracy;
      _selectedName = isCoordinateResult ? '' : result.name;
      _resolvedAddress = hasReadableAddress ? trimmedAddress : '';
      _addressText = hasReadableAddress ? trimmedAddress : '';
      _statusText = '已选择：${result.name}';
    });

    if (_mapReady) {
      _moveCamera(target, zoom: targetZoom);
    } else {
      _pendingCameraTarget = target;
      _pendingCameraZoom = targetZoom;
    }

    if (isCoordinateResult || isNativeFallbackAddress || !hasReadableAddress) {
      _reverseGeocode(target);
    }
  }

  // ==================== 设备定位与地图交互 ====================

  Future<void> _locateCurrent({bool isStartup = false}) async {
    final seq = ++_locateSeq;
    if (isStartup) {
      _isLoading = true;
      _statusText = '正在获取当前位置...';
      _settingsErrorType = null;
    } else {
      setState(() {
        _isLoading = true;
        _statusText = '正在定位到当前位置...';
        _settingsErrorType = null;
      });
    }

    final outcome = await DeviceLocationService.getCurrentLocation(
      includeAddress: false,
    );
    if (!mounted || seq != _locateSeq) return;

    if (outcome.isSuccess && outcome.location != null) {
      final loc = outcome.location!;
      final target = LatLng(loc.latitude, loc.longitude);
      setState(() {
        _isLoading = false;
        _settingsErrorType = null;
        _selectedName = '';
        _statusText = '已定位到当前位置，可拖动地图微调';
      });
      _updateSelection(
        target,
        accuracy: loc.accuracy,
        fetchAddress: true,
        immediateGeocode: true,
      );
      return;
    }

    final errorType = outcome.errorType;
    final canOpenSettings =
        _isMobilePlatform &&
        (errorType == DeviceLocationErrorType.permissionDeniedForever ||
            errorType == DeviceLocationErrorType.serviceDisabled);

    final fallbackMessage = outcome.message.isNotEmpty
        ? outcome.message
        : '定位失败，可拖动地图手动选择';

    setState(() {
      _isLoading = false;
      _settingsErrorType = canOpenSettings ? errorType : null;
      _statusText = fallbackMessage.contains('手动')
          ? fallbackMessage
          : '$fallbackMessage，可拖动地图手动选择';
    });

    if (_resolvedAddress.isEmpty && _addressText.isEmpty) {
      _reverseGeocode(_selectedPosition);
    }
  }

  void _onMapCreated(MapLibreMapController controller) {
    _mapController = controller;
  }

  void _onStyleLoaded() {
    _mapReady = true;
    final pending = _pendingCameraTarget;
    final pendingZoom = _pendingCameraZoom;
    _pendingCameraTarget = null;
    _pendingCameraZoom = null;
    if (pending != null) {
      _moveCamera(pending, zoom: pendingZoom);
    }
  }

  /// 手指松开、相机停下来之后，屏幕中心那个点就是选中的位置。
  void _onCameraIdle() {
    final camera = _mapController?.cameraPosition;
    if (camera == null) return;

    final ignoreTarget = _ignoreIdleNearTarget;
    if (ignoreTarget != null) {
      _ignoreIdleNearTarget = null;
      final distToProgrammatic = CoordTransform.distanceMeters(
        camera.target.latitude,
        camera.target.longitude,
        ignoreTarget.latitude,
        ignoreTarget.longitude,
      );
      if (distToProgrammatic < 5.0) {
        setState(() {
          _currentZoom = camera.zoom;
        });
        return;
      }
    }

    final movedMeters = CoordTransform.distanceMeters(
      camera.target.latitude,
      camera.target.longitude,
      _selectedPosition.latitude,
      _selectedPosition.longitude,
    );
    if (movedMeters < 0.5) {
      setState(() {
        _currentZoom = camera.zoom;
      });
      return;
    }

    // 用户手动拖动地图后，取消尚未返回的定位结果以免回跳，并清除先前选中的地点名
    _locateSeq++;
    setState(() {
      _isLoading = false;
      _currentZoom = camera.zoom;
      _selectedPosition = camera.target;
      _selectedName = '';
      _statusText = '已选择地图中心位置，可继续拖动微调';
    });
    _scheduleReverseGeocode(camera.target);
  }

  void _moveCamera(
    LatLng target, {
    double? zoom,
    bool preserveExactTarget = true,
  }) {
    if (preserveExactTarget) {
      _ignoreIdleNearTarget = target;
    }
    _mapController?.animateCamera(
      CameraUpdate.newLatLngZoom(target, zoom ?? _currentZoom),
    );
  }

  void _scheduleReverseGeocode(LatLng target) {
    _reverseGeocodeDebounce?.cancel();
    _reverseGeocodeDebounce = Timer(const Duration(milliseconds: 500), () {
      _reverseGeocode(target);
    });
  }

  Future<void> _reverseGeocode(
    LatLng target, {
    bool fromInitState = false,
  }) async {
    _reverseGeocodeDebounce?.cancel();
    final seq = ++_geocodeSeq;
    if (fromInitState) {
      _isGeocoding = true;
    } else if (mounted) {
      setState(() {
        _isGeocoding = true;
      });
    }

    final result = await DeviceLocationService.reverseGeocode(
      target.latitude,
      target.longitude,
      crs: CoordinateSystem.wgs84,
    );
    if (!mounted || seq != _geocodeSeq) return;

    final fallback = _formatCoordinateText(target);
    final trimmed = result.trim();
    final hasReadableAddress = trimmed.isNotEmpty && trimmed != fallback;

    setState(() {
      _isGeocoding = false;
      _resolvedAddress = hasReadableAddress ? trimmed : '';
      _addressText = hasReadableAddress ? trimmed : '';
    });
  }

  void _updateSelection(
    LatLng target, {
    double? accuracy,
    bool fetchAddress = true,
    bool immediateGeocode = false,
  }) {
    setState(() {
      _selectedPosition = target;
      _selectedAccuracy = accuracy ?? _selectedAccuracy;
      if (fetchAddress) {
        _resolvedAddress = '';
        _addressText = '';
      }
    });
    if (_mapReady) {
      _moveCamera(target);
    } else {
      _pendingCameraTarget = target;
      _pendingCameraZoom = null;
    }
    if (fetchAddress) {
      if (immediateGeocode) {
        _reverseGeocode(target);
      } else {
        _scheduleReverseGeocode(target);
      }
    }
  }

  Future<void> _recenterToCurrent() async {
    _dismissSearchOverlay();
    await _locateCurrent(isStartup: false);
  }

  Future<void> _openFavoritePicker() async {
    _dismissSearchOverlay();
    final fav = await showFavoritePickerSheet(
      context,
      controller: _locationController,
      title: '跳转到收藏位置',
    );
    if (fav == null || !mounted) return;

    _locateSeq++;
    _reverseGeocodeDebounce?.cancel();
    _geocodeSeq++;

    final wgs = fav.wgs84Coords;
    final target = LatLng(wgs[0], wgs[1]);

    setState(() {
      _isLoading = false;
      _isGeocoding = false;
      _selectedPosition = target;
      _selectedAccuracy = fav.accuracy;
      _selectedName = fav.name;
      _resolvedAddress = fav.address.trim();
      _addressText = fav.address.trim();
      _statusText = '已定位到收藏：${fav.name}';
    });

    if (_mapReady) {
      _moveCamera(target);
    } else {
      _pendingCameraTarget = target;
      _pendingCameraZoom = null;
    }
  }

  Future<void> _openManualCoordDialog() async {
    _dismissSearchOverlay();
    final result = await showManualCoordDialog(
      context,
      initialLat: _selectedPosition.latitude,
      initialLon: _selectedPosition.longitude,
      initialCrs: CoordinateSystem.wgs84,
      initialAccuracy: _selectedAccuracy,
      title: '手动输入坐标',
      confirmLabel: '定位到此处',
    );
    if (result == null || !mounted) return;

    _locateSeq++;
    final wgs = CoordTransform.toWgs84(
      result.latitude,
      result.longitude,
      result.crs,
    );
    final target = LatLng(wgs[0], wgs[1]);

    setState(() {
      _isLoading = false;
      _selectedName = '';
      _statusText = '已定位到输入坐标，可拖动地图微调';
    });

    _updateSelection(
      target,
      accuracy: result.accuracy,
      fetchAddress: true,
      immediateGeocode: true,
    );
  }

  Future<void> _favoriteCurrentPoint() async {
    _dismissSearchOverlay();
    final nearby = _locationController.findNearbyFavorite(
      _selectedPosition.latitude,
      _selectedPosition.longitude,
      crs: CoordinateSystem.wgs84,
    );
    if (nearby != null) {
      toastSuccess0('该位置已收藏：${nearby.name}');
      return;
    }

    final initialAddress = _resolvedAddress.isNotEmpty
        ? _resolvedAddress
        : (_addressText.isNotEmpty &&
                  _addressText != _formatCoordinateText(_selectedPosition)
              ? _addressText
              : null);

    final edit = await showSaveFavoriteDialog(
      context,
      initialLat: _selectedPosition.latitude,
      initialLon: _selectedPosition.longitude,
      initialAccuracy: _selectedAccuracy,
      initialCrs: CoordinateSystem.wgs84,
      initialName: _selectedName.isNotEmpty ? _selectedName : null,
      initialAddress: initialAddress,
      showSelectAfterSave: widget.args.mode != LocationPickerMode.pickFavorite,
      defaultSelectAfterSave: false,
    );
    if (edit == null || !mounted) return;

    await _locationController.addFavorite(
      name: edit.name,
      address: edit.address,
      latitude: edit.latitude,
      longitude: edit.longitude,
      accuracy: edit.accuracy,
      crs: edit.crs,
      isPinned: edit.isPinned,
      selectAfterSave: edit.selectAfterSave,
    );
    if (!mounted) return;
    toastSuccess0('已收藏「${edit.name}」');
  }

  Future<void> _openSystemSettings() async {
    if (_settingsErrorType == DeviceLocationErrorType.serviceDisabled) {
      await DeviceLocationService.openLocationSettings();
    } else {
      await DeviceLocationService.openSystemAppSettings();
    }
  }

  void _confirmSelection() {
    _dismissSearchOverlay();
    final result = LocationSelectionResult(
      latitude: _selectedPosition.latitude,
      longitude: _selectedPosition.longitude,
      accuracy: _selectedAccuracy,
      crs: CoordinateSystem.wgs84,
      name: _selectedName.isNotEmpty ? _selectedName : null,
      address: _resolvedAddress.isNotEmpty ? _resolvedAddress : null,
    );
    Get.back(result: result);
  }

  String _formatCoordinateText(LatLng target) =>
      '${target.latitude.toStringAsFixed(6)}, ${target.longitude.toStringAsFixed(6)}';

  // ==================== 浮层搜索 UI 构建 ====================

  Widget _buildFloatingSearchOverlay(
    BuildContext context,
    BoxConstraints mapConstraints,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final media = MediaQuery.of(context);
    final keyboardHeight = media.viewInsets.bottom;

    // 计算下拉面板最大高度，避免在软键盘弹起、横屏或分屏小窗上溢出
    final visibleAboveKeyboard =
        media.size.height - media.padding.top - kToolbarHeight - keyboardHeight;
    final availableHeight =
        (visibleAboveKeyboard < mapConstraints.maxHeight
            ? visibleAboveKeyboard
            : mapConstraints.maxHeight) -
        84;
    final maxDropdownHeight = availableHeight <= 0
        ? 0.0
        : availableHeight.clamp(0.0, 280.0);

    return Positioned(
      top: 12,
      left: 12,
      right: 12,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            elevation: 3,
            shadowColor: Colors.black.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(12),
            color: scheme.surface,
            clipBehavior: Clip.antiAlias,
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              textInputAction: TextInputAction.search,
              onChanged: _onSearchChanged,
              onSubmitted: _onSearchSubmitted,
              decoration: InputDecoration(
                hintText: '搜索地点、教学楼或输入 纬度,经度',
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 14,
                ),
                prefixIcon: const Icon(Icons.search),
                suffixIconConstraints: const BoxConstraints(
                  minWidth: 40,
                  minHeight: 40,
                ),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_isSearching)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    if (_searchController.text.isNotEmpty)
                      IconButton(
                        tooltip: '清除',
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: _clearSearchInput,
                      )
                    else if (_isSearchExpanded)
                      IconButton(
                        tooltip: '收起搜索',
                        icon: const Icon(Icons.keyboard_arrow_up, size: 20),
                        onPressed: _dismissSearchOverlay,
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (_isSearchExpanded && maxDropdownHeight >= 96) ...[
            const SizedBox(height: 8),
            Material(
              elevation: 4,
              shadowColor: Colors.black.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(12),
              color: scheme.surface,
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxDropdownHeight),
                child: _buildSearchDropdownContent(theme, scheme),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSearchDropdownContent(ThemeData theme, ColorScheme scheme) {
    final trimmedQuery = _searchController.text.trim();
    if (trimmedQuery.isEmpty) {
      return _buildSearchHistoryPanel(theme, scheme);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_searchWarning != null && _searchWarning!.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            color: Colors.amber.withValues(alpha: 0.14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline,
                  size: 16,
                  color: Colors.amber.shade900,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _searchWarning!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: Colors.amber.shade900,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (_searchResults.isNotEmpty)
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              primary: false,
              padding: const EdgeInsets.symmetric(vertical: 4),
              itemCount: _searchResults.length,
              separatorBuilder: (_, _) =>
                  const Divider(height: 1, indent: 48, endIndent: 12),
              itemBuilder: (context, index) =>
                  _buildSearchResultTile(theme, scheme, _searchResults[index]),
            ),
          )
        else if (_isSearching || !_hasSearched)
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '正在搜索地点...',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              child: Text(
                '未找到相关地点，试试换个关键词或直接拖动地图选点',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildSearchHistoryPanel(ThemeData theme, ColorScheme scheme) {
    if (_searchHistory.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Row(
          children: [
            Icon(
              Icons.tips_and_updates_outlined,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '可搜索校名、教学楼、地标，或直接粘贴经纬度',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 6, 4),
          child: Row(
            children: [
              Text(
                '最近搜索',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: _clearSearchHistory,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('清空'),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Flexible(
          child: ListView.separated(
            shrinkWrap: true,
            primary: false,
            padding: const EdgeInsets.symmetric(vertical: 2),
            itemCount: _searchHistory.length,
            separatorBuilder: (_, _) =>
                const Divider(height: 1, indent: 44, endIndent: 12),
            itemBuilder: (context, index) {
              final term = _searchHistory[index];
              return ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                contentPadding: const EdgeInsets.only(left: 14, right: 4),
                leading: Icon(
                  Icons.history,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
                title: Text(
                  term,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                trailing: IconButton(
                  tooltip: '删除记录',
                  icon: Icon(
                    Icons.close,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                  onPressed: () => _removeHistoryItem(term),
                ),
                onTap: () => _applyHistoryQuery(term),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSearchResultTile(
    ThemeData theme,
    ColorScheme scheme,
    PlaceSearchResult result,
  ) {
    final IconData leadingIcon;
    final Color leadingColor;
    String? badgeLabel;
    Color? badgeBg;
    Color? badgeFg;

    switch (result.source) {
      case PlaceSearchSource.favorite:
        leadingIcon = Icons.star;
        leadingColor = Colors.amber.shade700;
        badgeLabel = '收藏';
        badgeBg = Colors.amber.withValues(alpha: 0.16);
        badgeFg = Colors.amber.shade900;
      case PlaceSearchSource.coordinate:
        leadingIcon = Icons.my_location;
        leadingColor = Colors.teal;
        badgeLabel = '坐标';
        badgeBg = Colors.teal.withValues(alpha: 0.14);
        badgeFg = Colors.teal.shade800;
      case PlaceSearchSource.nominatim:
      case PlaceSearchSource.photon:
      case PlaceSearchSource.nativeGeocoder:
        leadingIcon = Icons.place_outlined;
        leadingColor = scheme.onSurfaceVariant;
    }

    final distanceText = result.formattedDistance;

    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      leading: Icon(leadingIcon, size: 20, color: leadingColor),
      title: Row(
        children: [
          Expanded(
            child: Text(
              result.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (badgeLabel != null) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                badgeLabel,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: badgeFg,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ],
      ),
      subtitle: result.address.isNotEmpty
          ? Text(
              result.address,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            )
          : null,
      trailing: distanceText != null
          ? Text(
              distanceText,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            )
          : null,
      onTap: () => _selectSearchResult(result),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final coordLine = '${_formatCoordinateText(_selectedPosition)} · WGS-84';
    final displayAddress = _addressText.trim();
    final showAddressLine =
        displayAddress.isNotEmpty &&
        displayAddress != _formatCoordinateText(_selectedPosition);

    return PopScope(
      canPop: !_isSearchExpanded,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isSearchExpanded) {
          _dismissSearchOverlay();
        }
      },
      child: Scaffold(
        // 避免软键盘弹出时挤压地图导致中心大头针漂移
        resizeToAvoidBottomInset: false,
        appBar: AppBar(
          title: Text(_pageTitle),
          actions: [
            IconButton(
              tooltip: '收藏的位置',
              icon: const Icon(Icons.bookmarks_outlined),
              onPressed: _openFavoritePicker,
            ),
            IconButton(
              tooltip: '手动输入坐标',
              icon: const Icon(Icons.edit_location_alt_outlined),
              onPressed: _openManualCoordDialog,
            ),
            IconButton(
              tooltip: '定位到当前位置',
              icon: const Icon(Icons.my_location_outlined),
              onPressed: _isLoading ? null : _recenterToCurrent,
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return Stack(
                    children: [
                      MapLibreMap(
                        styleString: MapConfig.tileStyleUrl,
                        initialCameraPosition: CameraPosition(
                          target: _selectedPosition,
                          zoom: _currentZoom,
                        ),
                        trackCameraPosition: true,
                        myLocationEnabled: false,
                        rotateGesturesEnabled: false,
                        tiltGesturesEnabled: false,
                        minMaxZoomPreference: const MinMaxZoomPreference(1, 20),
                        onMapCreated: _onMapCreated,
                        onStyleLoadedCallback: _onStyleLoaded,
                        onCameraIdle: _onCameraIdle,
                      ),
                      const IgnorePointer(
                        child: Center(
                          child: Icon(
                            Icons.place,
                            size: 48,
                            color: Colors.redAccent,
                          ),
                        ),
                      ),
                      if (_isLoading)
                        const Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: LinearProgressIndicator(minHeight: 3),
                        ),
                      if (_isSearchExpanded)
                        Positioned.fill(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _dismissSearchOverlay,
                            child: ColoredBox(
                              color: Colors.black.withValues(alpha: 0.08),
                            ),
                          ),
                        ),
                      _buildFloatingSearchOverlay(context, constraints),
                    ],
                  );
                },
              ),
            ),
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: scheme.surface,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 12,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Text(
                              _statusText,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Obx(() {
                            // 显式依赖收藏列表变化，保证收藏增删后星标立即刷新
                            final _ = _locationController.favorites.length;
                            final nearby = _locationController
                                .findNearbyFavorite(
                                  _selectedPosition.latitude,
                                  _selectedPosition.longitude,
                                  crs: CoordinateSystem.wgs84,
                                );
                            final isFavorited = nearby != null;
                            return TextButton.icon(
                              onPressed: _favoriteCurrentPoint,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              icon: Icon(
                                isFavorited ? Icons.star : Icons.star_border,
                                size: 20,
                                color: isFavorited
                                    ? Colors.amber.shade700
                                    : scheme.primary,
                              ),
                              label: Text(isFavorited ? '已收藏' : '收藏此点'),
                            );
                          }),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (showAddressLine) ...[
                        Text(
                          displayAddress,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 2),
                      ] else if (_isGeocoding) ...[
                        Text(
                          '正在解析地址...',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 2),
                      ],
                      Text(
                        coordLine,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '提示：地图瓦片来自 OpenFreeMap，如果您位于中国大陆，可能需要科学上网才能加载。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.outline,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _isLoading ? null : _recenterToCurrent,
                              icon: _isLoading
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.gps_fixed),
                              label: Text(_isLoading ? '定位中...' : '使用当前位置'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton(
                              onPressed: _confirmSelection,
                              child: Text(_confirmButtonLabel),
                            ),
                          ),
                        ],
                      ),
                      if (_canOpenSettings) ...[
                        const SizedBox(height: 4),
                        TextButton(
                          onPressed: _openSystemSettings,
                          child: Text(
                            _settingsErrorType ==
                                    DeviceLocationErrorType.serviceDisabled
                                ? '前往系统设置开启定位服务'
                                : '前往系统设置开启位置权限',
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
