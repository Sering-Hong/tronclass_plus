import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';
import 'package:tronclass/utils/coord_transform.dart';

/// 归一化地点/教室名称（去空白、标点并转小写），用于跨来源去重与匹配。
String normalizeLocationName(String raw) {
  return raw
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[\s,，.。·\-_/\\()（）【】\[\]]+'), '');
}

/// 去除括号补充说明后归一化名称（如 "致理楼L1-307（机房）" -> "致理楼l1307"）。
String normalizeLocationBaseName(String raw) {
  final stripped = raw.replaceAll(RegExp(r'[（(][^）)]*[）)]'), '');
  return normalizeLocationName(stripped);
}

/// 雷达签到定位模式
enum LocationMode {
  /// 签到时自动使用设备当前实时 GPS 位置
  currentGps,

  /// 使用收藏位置或自定义固定位置
  preset,

  /// 每次点名时打开地图手动选点
  pickOnRollcall;

  static LocationMode fromName(String? name) {
    if (name == null || name.isEmpty) {
      return LocationMode.pickOnRollcall;
    }
    for (final mode in LocationMode.values) {
      if (mode.name == name) {
        return mode;
      }
    }
    return LocationMode.pickOnRollcall;
  }
}

/// 收藏/缓存的签到位置实体
class SavedLocation {
  final String id;
  final String name;
  final String address;
  final double latitude;
  final double longitude;
  final double accuracy;
  final CoordinateSystem crs;
  final bool isPinned;
  final DateTime createdAt;
  final DateTime updatedAt;

  const SavedLocation({
    required this.id,
    required this.name,
    this.address = '',
    required this.latitude,
    required this.longitude,
    this.accuracy = 30.0,
    this.crs = CoordinateSystem.wgs84,
    this.isPinned = false,
    required this.createdAt,
    required this.updatedAt,
  });

  SavedLocation copyWith({
    String? id,
    String? name,
    String? address,
    double? latitude,
    double? longitude,
    double? accuracy,
    CoordinateSystem? crs,
    bool? isPinned,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return SavedLocation(
      id: id ?? this.id,
      name: name ?? this.name,
      address: address ?? this.address,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      accuracy: accuracy ?? this.accuracy,
      crs: crs ?? this.crs,
      isPinned: isPinned ?? this.isPinned,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  LocationSelectionResult toSelectionResult() {
    return LocationSelectionResult(
      latitude: latitude,
      longitude: longitude,
      accuracy: accuracy,
      crs: crs,
      name: name.isEmpty ? null : name,
      address: address.isEmpty ? null : address,
    );
  }

  /// 统一转换为 WGS-84 坐标 `[lat, lon]`
  List<double> get wgs84Coords =>
      CoordTransform.toWgs84(latitude, longitude, crs);

  /// 统一转换为 GCJ-02 坐标 `[lat, lon]`
  List<double> get gcj02Coords =>
      CoordTransform.toGcj02(latitude, longitude, crs);

  /// 格式化坐标文本
  String get formattedCoords =>
      '${latitude.toStringAsFixed(6)}, ${longitude.toStringAsFixed(6)}';

  /// 坐标系展示标签
  String get crsLabel => crs == CoordinateSystem.gcj02 ? 'GCJ-02' : 'WGS-84';

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'address': address,
      'latitude': latitude,
      'longitude': longitude,
      'accuracy': accuracy,
      'crs': crs.name,
      'isPinned': isPinned,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  static SavedLocation? fromJson(Map<String, dynamic> json) {
    final rawId = json['id'] is String ? (json['id'] as String).trim() : null;
    if (rawId == null || rawId.isEmpty) {
      return null;
    }

    final latitude = _parseFiniteDouble(json['latitude']);
    final longitude = _parseFiniteDouble(json['longitude']);
    if (latitude == null ||
        longitude == null ||
        latitude < -90.0 ||
        latitude > 90.0 ||
        longitude < -180.0 ||
        longitude > 180.0) {
      return null;
    }

    final rawAccuracy = _parseFiniteDouble(json['accuracy']);
    final accuracy = (rawAccuracy != null && rawAccuracy > 0)
        ? rawAccuracy.clamp(0.0, 100000.0).toDouble()
        : 30.0;

    final rawName = json['name'] is String
        ? (json['name'] as String).trim()
        : '';
    final name = rawName.isEmpty ? '未命名位置' : rawName;
    final address = json['address'] is String
        ? (json['address'] as String).trim()
        : '';

    final crsRaw = (json['crs'] is String ? json['crs'] as String : null)
        ?.trim()
        .toLowerCase()
        .replaceAll('-', '');
    final crs = CoordinateSystem.values.firstWhere(
      (e) => e.name == crsRaw,
      orElse: () => CoordinateSystem.wgs84,
    );

    final createdAt =
        _parseDateTime(json['createdAt']) ??
        DateTime.fromMillisecondsSinceEpoch(0);
    final updatedAt = _parseDateTime(json['updatedAt']) ?? createdAt;

    return SavedLocation(
      id: rawId,
      name: name,
      address: address,
      latitude: latitude,
      longitude: longitude,
      accuracy: accuracy,
      crs: crs,
      isPinned: json['isPinned'] == true,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  static double? _parseFiniteDouble(dynamic value) {
    if (value is num) {
      final result = value.toDouble();
      return result.isFinite ? result : null;
    }
    if (value is String) {
      final result = double.tryParse(value.trim());
      if (result != null && result.isFinite) {
        return result;
      }
    }
    return null;
  }

  static DateTime? _parseDateTime(dynamic value) {
    if (value is String && value.isNotEmpty) {
      return DateTime.tryParse(value);
    }
    if (value is int) {
      return DateTime.fromMillisecondsSinceEpoch(value);
    }
    return null;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SavedLocation &&
        other.id == id &&
        other.name == name &&
        other.address == address &&
        other.latitude == latitude &&
        other.longitude == longitude &&
        other.accuracy == accuracy &&
        other.crs == crs &&
        other.isPinned == isPinned &&
        other.createdAt == createdAt &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    address,
    latitude,
    longitude,
    accuracy,
    crs,
    isPinned,
    createdAt,
    updatedAt,
  );
}

/// 当前生效的定位配置
class ActiveLocationConfig {
  final LocationMode mode;
  final String? selectedFavoriteId;
  final SavedLocation? customLocation;
  final SavedLocation? lastRealLocation;

  /// 已收藏/已确认教室在自动点名时是否跳过地图确认，直接切换定位并开始点名。
  final bool quickAutoRollcall;

  const ActiveLocationConfig({
    this.mode = LocationMode.pickOnRollcall,
    this.selectedFavoriteId,
    this.customLocation,
    this.lastRealLocation,
    this.quickAutoRollcall = true,
  });

  ActiveLocationConfig copyWith({
    LocationMode? mode,
    String? selectedFavoriteId,
    bool clearSelectedFavoriteId = false,
    SavedLocation? customLocation,
    bool clearCustomLocation = false,
    SavedLocation? lastRealLocation,
    bool clearLastRealLocation = false,
    bool? quickAutoRollcall,
  }) {
    return ActiveLocationConfig(
      mode: mode ?? this.mode,
      selectedFavoriteId: clearSelectedFavoriteId
          ? null
          : (selectedFavoriteId ?? this.selectedFavoriteId),
      customLocation: clearCustomLocation
          ? null
          : (customLocation ?? this.customLocation),
      lastRealLocation: clearLastRealLocation
          ? null
          : (lastRealLocation ?? this.lastRealLocation),
      quickAutoRollcall: quickAutoRollcall ?? this.quickAutoRollcall,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'mode': mode.name,
      if (selectedFavoriteId != null) 'selectedFavoriteId': selectedFavoriteId,
      if (customLocation != null) 'customLocation': customLocation!.toJson(),
      if (lastRealLocation != null)
        'lastRealLocation': lastRealLocation!.toJson(),
      'quickAutoRollcall': quickAutoRollcall,
    };
  }

  factory ActiveLocationConfig.fromJson(Map<String, dynamic> json) {
    final mode = LocationMode.fromName(
      json['mode'] is String ? json['mode'] as String : null,
    );

    final rawFavId = json['selectedFavoriteId'] is String
        ? (json['selectedFavoriteId'] as String).trim()
        : null;
    final selectedFavoriteId = (rawFavId == null || rawFavId.isEmpty)
        ? null
        : rawFavId;

    final rawCustom = json['customLocation'];
    final customLocation = rawCustom is Map
        ? SavedLocation.fromJson(Map<String, dynamic>.from(rawCustom))
        : null;

    final rawLastReal = json['lastRealLocation'];
    final lastRealLocation = rawLastReal is Map
        ? SavedLocation.fromJson(Map<String, dynamic>.from(rawLastReal))
        : null;

    final quickAutoRollcall = json['quickAutoRollcall'] is bool
        ? json['quickAutoRollcall'] as bool
        : true;

    return ActiveLocationConfig(
      mode: mode,
      selectedFavoriteId: selectedFavoriteId,
      customLocation: customLocation,
      lastRealLocation: lastRealLocation,
      quickAutoRollcall: quickAutoRollcall,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ActiveLocationConfig &&
        other.mode == mode &&
        other.selectedFavoriteId == selectedFavoriteId &&
        other.customLocation == customLocation &&
        other.lastRealLocation == lastRealLocation &&
        other.quickAutoRollcall == quickAutoRollcall;
  }

  @override
  int get hashCode => Object.hash(
    mode,
    selectedFavoriteId,
    customLocation,
    lastRealLocation,
    quickAutoRollcall,
  );
}
