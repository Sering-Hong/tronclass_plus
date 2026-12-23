import 'dart:math';

import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';

class CoordTransform {
  static const double _pi = pi;
  static const double _xPi = pi * 3000.0 / 180.0;
  static const double _a = 6378245.0;
  static const double _ee = 0.00669342162296594323;
  static const double _earthRadiusMeters = 6371000.0;

  /// 判断经纬度是否为有限数值且落在合法范围（纬度 [-90, 90]，经度 [-180, 180]）。
  /// 当 [rejectNullIsland] 为 true 时，额外拒绝 `(0.0, 0.0)` 占位坐标。
  static bool isValidCoordinate(
    double lat,
    double lon, {
    bool rejectNullIsland = false,
  }) {
    if (!lat.isFinite || !lon.isFinite) {
      return false;
    }
    if (lat < -90.0 || lat > 90.0 || lon < -180.0 || lon > 180.0) {
      return false;
    }
    if (rejectNullIsland && lat == 0.0 && lon == 0.0) {
      return false;
    }
    return true;
  }

  static bool _outOfChina(double lat, double lon) {
    if (!isValidCoordinate(lat, lon)) {
      return true;
    }
    if (lon < 72.004 || lon > 137.8347) {
      return true;
    }
    if (lat < 0.8293 || lat > 55.8271) {
      return true;
    }
    return false;
  }

  static double _transformLat(double x, double y) {
    double ret =
        -100.0 +
        2.0 * x +
        3.0 * y +
        0.2 * y * y +
        0.1 * x * y +
        0.2 * sqrt(x.abs());
    ret += (20.0 * sin(6.0 * x * _pi) + 20.0 * sin(2.0 * x * _pi)) * 2.0 / 3.0;
    ret += (20.0 * sin(y * _pi) + 40.0 * sin(y / 3.0 * _pi)) * 2.0 / 3.0;
    ret +=
        (160.0 * sin(y / 12.0 * _pi) + 320 * sin(y * _pi / 30.0)) * 2.0 / 3.0;
    return ret;
  }

  static double _transformLon(double x, double y) {
    double ret =
        300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(x.abs());
    ret += (20.0 * sin(6.0 * x * _pi) + 20.0 * sin(2.0 * x * _pi)) * 2.0 / 3.0;
    ret += (20.0 * sin(x * _pi) + 40.0 * sin(x / 3.0 * _pi)) * 2.0 / 3.0;
    ret +=
        (150.0 * sin(x / 12.0 * _pi) + 300.0 * sin(x / 30.0 * _pi)) * 2.0 / 3.0;
    return ret;
  }

  /// 将 WGS-84 坐标转换为 GCJ-02（火星坐标）。
  static List<double> wgs84ToGcj02(double lat, double lon) {
    if (_outOfChina(lat, lon)) {
      return [lat, lon];
    }
    double dLat = _transformLat(lon - 105.0, lat - 35.0);
    double dLon = _transformLon(lon - 105.0, lat - 35.0);
    double radLat = lat / 180.0 * _pi;
    double magic = sin(radLat);
    magic = 1 - _ee * magic * magic;
    double sqrtMagic = sqrt(magic);
    dLat = (dLat * 180.0) / ((_a * (1 - _ee)) / (magic * sqrtMagic) * _pi);
    dLon = (dLon * 180.0) / (_a / sqrtMagic * cos(radLat) * _pi);
    double mgLat = lat + dLat;
    double mgLon = lon + dLon;
    return [mgLat, mgLon];
  }

  /// 通过迭代反演将 GCJ-02 坐标转换为 WGS-84，精度优于 1 厘米。
  static List<double> gcj02ToWgs84(double lat, double lon) {
    if (_outOfChina(lat, lon)) {
      return [lat, lon];
    }
    double wgsLat = lat;
    double wgsLon = lon;
    for (int i = 0; i < 10; i++) {
      final projected = wgs84ToGcj02(wgsLat, wgsLon);
      final dLat = projected[0] - lat;
      final dLon = projected[1] - lon;
      wgsLat -= dLat;
      wgsLon -= dLon;
      if (dLat.abs() < 1e-8 && dLon.abs() < 1e-8) {
        break;
      }
    }
    return [wgsLat, wgsLon];
  }

  /// 按源坐标系统一转换为 GCJ-02。
  static List<double> toGcj02(double lat, double lon, CoordinateSystem crs) {
    if (crs == CoordinateSystem.gcj02) {
      return [lat, lon];
    }
    return wgs84ToGcj02(lat, lon);
  }

  /// 按源坐标系统一转换为 WGS-84。
  static List<double> toWgs84(double lat, double lon, CoordinateSystem crs) {
    if (crs == CoordinateSystem.wgs84) {
      return [lat, lon];
    }
    return gcj02ToWgs84(lat, lon);
  }

  /// 将 GCJ-02（火星坐标）转换为 BD-09（百度坐标）。
  static List<double> gcj02ToBd09(double lat, double lon) {
    if (_outOfChina(lat, lon)) {
      return [lat, lon];
    }
    final z = sqrt(lon * lon + lat * lat) + 0.00002 * sin(lat * _xPi);
    final theta = atan2(lat, lon) + 0.000003 * cos(lon * _xPi);
    final bdLon = z * cos(theta) + 0.0065;
    final bdLat = z * sin(theta) + 0.006;
    return [bdLat, bdLon];
  }

  /// 将 BD-09（百度坐标）转换为 GCJ-02（火星坐标）。
  static List<double> bd09ToGcj02(double lat, double lon) {
    if (_outOfChina(lat, lon)) {
      return [lat, lon];
    }
    final x = lon - 0.0065;
    final y = lat - 0.006;
    final z = sqrt(x * x + y * y) - 0.00002 * sin(y * _xPi);
    final theta = atan2(y, x) - 0.000003 * cos(x * _xPi);
    final gcjLon = z * cos(theta);
    final gcjLat = z * sin(theta);
    return [gcjLat, gcjLon];
  }

  /// 将 BD-09（百度坐标）转换为 WGS-84。
  static List<double> bd09ToWgs84(double lat, double lon) {
    final gcj = bd09ToGcj02(lat, lon);
    return gcj02ToWgs84(gcj[0], gcj[1]);
  }

  /// 将 WGS-84 坐标转换为 BD-09（百度坐标）。
  static List<double> wgs84ToBd09(double lat, double lon) {
    final gcj = wgs84ToGcj02(lat, lon);
    return gcj02ToBd09(gcj[0], gcj[1]);
  }

  /// 使用 Haversine 公式计算两点间的球面距离（单位：米）。
  static double distanceMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    if (!isValidCoordinate(lat1, lon1) || !isValidCoordinate(lat2, lon2)) {
      return double.infinity;
    }
    final dLat = _degToRad(lat2 - lat1);
    final dLon = _degToRad(lon2 - lon1);
    final radLat1 = _degToRad(lat1);
    final radLat2 = _degToRad(lat2);
    final sinHalfLat = sin(dLat / 2.0);
    final sinHalfLon = sin(dLon / 2.0);
    final a =
        sinHalfLat * sinHalfLat +
        cos(radLat1) * cos(radLat2) * sinHalfLon * sinHalfLon;
    final clampedA = a.clamp(0.0, 1.0);
    final c = 2.0 * atan2(sqrt(clampedA), sqrt(1.0 - clampedA));
    return _earthRadiusMeters * c;
  }

  static double _degToRad(double deg) => deg * _pi / 180.0;
}
