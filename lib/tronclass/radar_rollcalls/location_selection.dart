enum CoordinateSystem { wgs84, gcj02 }

/// 地图选点页面的使用模式
enum LocationPickerMode { signIn, pickConfig, pickFavorite }

/// 地图选点页面入参
class LocationPickerPageArgs {
  final int? rollcallId;
  final LocationPickerMode mode;
  final double? initialLatitude;
  final double? initialLongitude;
  final CoordinateSystem initialCrs;
  final String? title;
  final String? confirmLabel;

  /// 自动点名时预填的教室名、地址和搜索词。
  final String? initialName;
  final String? initialAddress;
  final String? initialQuery;

  const LocationPickerPageArgs({
    this.rollcallId,
    this.mode = LocationPickerMode.signIn,
    this.initialLatitude,
    this.initialLongitude,
    this.initialCrs = CoordinateSystem.wgs84,
    this.title,
    this.confirmLabel,
    this.initialName,
    this.initialAddress,
    this.initialQuery,
  });
}

class LocationSelectionResult {
  final double latitude;
  final double longitude;
  final double accuracy;
  final CoordinateSystem crs;
  final String? name;
  final String? address;

  const LocationSelectionResult({
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    this.crs = CoordinateSystem.wgs84,
    this.name,
    this.address,
  });

  Map<String, dynamic> toMap() {
    return {
      'latitude': latitude,
      'longitude': longitude,
      'accuracy': accuracy,
      'crs': crs.name.toUpperCase(),
      if (name != null) 'name': name,
      if (address != null) 'address': address,
    };
  }

  factory LocationSelectionResult.fromMap(Map<String, dynamic> map) {
    final crsRaw =
        (map['crs'] is String ? map['crs'] as String : null)
            ?.trim()
            .toLowerCase()
            .replaceAll('-', '') ??
        'wgs84';
    final crs = CoordinateSystem.values.firstWhere(
      (e) => e.name == crsRaw,
      orElse: () => CoordinateSystem.wgs84,
    );

    final rawLat = _parseFiniteDouble(map['latitude']);
    final rawLon = _parseFiniteDouble(map['longitude']);
    if (rawLat == null || rawLon == null) {
      throw const FormatException('Invalid latitude or longitude in map');
    }

    final rawAccuracy = _parseFiniteDouble(map['accuracy']);
    final accuracy = (rawAccuracy != null && rawAccuracy >= 0)
        ? rawAccuracy.clamp(0.0, 100000.0).toDouble()
        : 10.0;

    final rawName = map['name'];
    final rawAddress = map['address'];

    return LocationSelectionResult(
      latitude: rawLat.clamp(-90.0, 90.0).toDouble(),
      longitude: rawLon.clamp(-180.0, 180.0).toDouble(),
      accuracy: accuracy,
      crs: crs,
      name: rawName is String ? rawName : null,
      address: rawAddress is String ? rawAddress : null,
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
}
