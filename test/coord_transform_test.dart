import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';
import 'package:tronclass/utils/coord_transform.dart';

void main() {
  group('CoordTransform WGS-84 <-> GCJ-02 round-trip in China', () {
    const chineseCities = <String, (double, double)>{
      'Guilin': (25.2854, 110.3290),
      'Xiamen': (24.4798, 118.0894),
      'Beijing': (39.9042, 116.4074),
      'Shanghai': (31.2304, 121.4737),
      'Shenzhen': (22.5431, 114.0579),
    };

    for (final entry in chineseCities.entries) {
      test(
        '${entry.key}: wgs84 -> gcj02 -> wgs84 accuracy < 0.00001° (< ~1m)',
        () {
          final (lat, lon) = entry.value;
          final gcj = CoordTransform.wgs84ToGcj02(lat, lon);

          // Inside China the transform must apply a real GCJ-02 offset.
          final offsetMeters = CoordTransform.distanceMeters(
            lat,
            lon,
            gcj[0],
            gcj[1],
          );
          expect(offsetMeters, greaterThan(50.0));
          expect(offsetMeters, lessThan(1000.0));

          final recovered = CoordTransform.gcj02ToWgs84(gcj[0], gcj[1]);
          expect((recovered[0] - lat).abs(), lessThan(0.00001));
          expect((recovered[1] - lon).abs(), lessThan(0.00001));

          final roundTripMeters = CoordTransform.distanceMeters(
            lat,
            lon,
            recovered[0],
            recovered[1],
          );
          expect(roundTripMeters, lessThan(1.0));
        },
      );

      test('${entry.key}: gcj02 -> wgs84 -> gcj02 accuracy < 0.00001°', () {
        final (lat, lon) = entry.value;
        final wgs = CoordTransform.gcj02ToWgs84(lat, lon);
        final recoveredGcj = CoordTransform.wgs84ToGcj02(wgs[0], wgs[1]);

        expect((recoveredGcj[0] - lat).abs(), lessThan(0.00001));
        expect((recoveredGcj[1] - lon).abs(), lessThan(0.00001));
      });
    }
  });

  group('CoordTransform outside China', () {
    const foreignCities = <String, (double, double)>{
      'London': (51.5074, -0.1278),
      'New York': (40.7128, -74.0060),
      'Sydney': (-33.8688, 151.2093),
      'South of bounding box': (0.5000, 110.0000),
      'North of bounding box': (56.0000, 110.0000),
      'West of bounding box': (30.0000, 71.5000),
      'East of bounding box': (30.0000, 138.5000),
    };

    for (final entry in foreignCities.entries) {
      test('${entry.key} returns unchanged in both directions', () {
        final (lat, lon) = entry.value;
        expect(CoordTransform.wgs84ToGcj02(lat, lon), equals([lat, lon]));
        expect(CoordTransform.gcj02ToWgs84(lat, lon), equals([lat, lon]));
      });
    }
  });

  group('CoordTransform toGcj02 / toWgs84 double-conversion prevention', () {
    const guilinLat = 25.2854;
    const guilinLon = 110.3290;

    test('GCJ-02 passed to toGcj02 is returned unchanged', () {
      final result = CoordTransform.toGcj02(
        guilinLat,
        guilinLon,
        CoordinateSystem.gcj02,
      );
      expect(result, equals([guilinLat, guilinLon]));
    });

    test('WGS-84 passed to toWgs84 is returned unchanged', () {
      final result = CoordTransform.toWgs84(
        guilinLat,
        guilinLon,
        CoordinateSystem.wgs84,
      );
      expect(result, equals([guilinLat, guilinLon]));
    });

    test('WGS-84 passed to toGcj02 converts once and is idempotent under GCJ-02', () {
      final converted = CoordTransform.toGcj02(
        guilinLat,
        guilinLon,
        CoordinateSystem.wgs84,
      );
      expect(
        converted,
        equals(CoordTransform.wgs84ToGcj02(guilinLat, guilinLon)),
      );

      final secondPass = CoordTransform.toGcj02(
        converted[0],
        converted[1],
        CoordinateSystem.gcj02,
      );
      expect(secondPass, equals(converted));
    });

    test('GCJ-02 passed to toWgs84 converts once and matches gcj02ToWgs84', () {
      final converted = CoordTransform.toWgs84(
        guilinLat,
        guilinLon,
        CoordinateSystem.gcj02,
      );
      expect(
        converted,
        equals(CoordTransform.gcj02ToWgs84(guilinLat, guilinLon)),
      );

      final secondPass = CoordTransform.toWgs84(
        converted[0],
        converted[1],
        CoordinateSystem.wgs84,
      );
      expect(secondPass, equals(converted));
    });
  });

  group('CoordTransform distanceMeters', () {
    test('returns 0 for identical coordinates', () {
      expect(
        CoordTransform.distanceMeters(25.2854, 110.3290, 25.2854, 110.3290),
        equals(0.0),
      );
      expect(CoordTransform.distanceMeters(0.0, 0.0, 0.0, 0.0), equals(0.0));
    });

    test('matches known geographic distances within expected tolerance', () {
      // 1 degree of latitude on a 6371 km sphere is ~111,194.9 m.
      final oneDegLat = CoordTransform.distanceMeters(0.0, 110.0, 1.0, 110.0);
      expect(oneDegLat, closeTo(111194.9, 10.0));

      // Beijing (39.9042, 116.4074) to Shanghai (31.2304, 121.4737) is ~1068 km.
      final bjToSh = CoordTransform.distanceMeters(
        39.9042,
        116.4074,
        31.2304,
        121.4737,
      );
      expect(bjToSh, greaterThan(1050000.0));
      expect(bjToSh, lessThan(1090000.0));

      // Antipodal points should be ~pi * R and never produce NaN.
      final antipodal = CoordTransform.distanceMeters(0.0, 0.0, 0.0, 180.0);
      expect(antipodal.isFinite, isTrue);
      expect(antipodal, closeTo(pi * 6371000.0, 1.0));
    });

    test('is symmetric between any two points', () {
      final d1 = CoordTransform.distanceMeters(
        25.2854,
        110.3290,
        24.4798,
        118.0894,
      );
      final d2 = CoordTransform.distanceMeters(
        24.4798,
        118.0894,
        25.2854,
        110.3290,
      );
      expect(d1, closeTo(d2, 1e-6));
    });

    test('guards NaN, Infinity, out-of-range, and optional Null Island', () {
      expect(CoordTransform.isValidCoordinate(22.53, 113.93), isTrue);
      expect(CoordTransform.isValidCoordinate(0.0, 0.0), isTrue);
      expect(
        CoordTransform.isValidCoordinate(0.0, 0.0, rejectNullIsland: true),
        isFalse,
      );
      expect(CoordTransform.isValidCoordinate(double.nan, 113.93), isFalse);
      expect(CoordTransform.isValidCoordinate(22.53, double.infinity), isFalse);
      expect(CoordTransform.isValidCoordinate(90.1, 113.93), isFalse);
      expect(CoordTransform.isValidCoordinate(22.53, -180.1), isFalse);

      final nanResult = CoordTransform.wgs84ToGcj02(double.nan, 113.93);
      expect(nanResult[0].isNaN, isTrue);
      expect(nanResult[1], equals(113.93));

      expect(
        CoordTransform.gcj02ToWgs84(double.infinity, 113.93),
        equals([double.infinity, 113.93]),
      );
      expect(
        CoordTransform.distanceMeters(double.nan, 113.93, 22.53, 113.93),
        equals(double.infinity),
      );
      expect(
        CoordTransform.distanceMeters(95.0, 113.93, 22.53, 113.93),
        equals(double.infinity),
      );
    });
  });
}
