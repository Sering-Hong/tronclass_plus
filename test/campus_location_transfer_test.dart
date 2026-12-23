import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart';
import 'package:tronclass/campus/planner.dart';
import 'package:tronclass/tronclass/location/auto_rollcall.dart';
import 'package:tronclass/tronclass/location/campus_location_transfer.dart';
import 'package:tronclass/tronclass/location/location_manager_controller.dart';
import 'package:tronclass/tronclass/location/location_storage.dart';
import 'package:tronclass/tronclass/location/place_search_service.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';
import 'package:tronclass/utils/coord_transform.dart';

typedef _MockRequestHandler =
    Future<ResponseBody> Function(RequestOptions options);

class _MockHttpClientAdapter implements HttpClientAdapter {
  _MockHttpClientAdapter(this._handler);

  final _MockRequestHandler _handler;
  final List<RequestOptions> recordedRequests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    recordedRequests.add(options);
    return _handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(dynamic body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: const {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  group('CoordTransform BD-09 conversions', () {
    test('WGS-84 <-> BD-09 and GCJ-02 <-> BD-09 round-trip within 2m in China', () {
      const lat = 22.5359023;
      const lon = 113.9314749;

      final bd = CoordTransform.wgs84ToBd09(lat, lon);
      expect(
        CoordTransform.distanceMeters(lat, lon, bd[0], bd[1]),
        greaterThan(100.0),
      );

      final recoveredWgs = CoordTransform.bd09ToWgs84(bd[0], bd[1]);
      expect(
        CoordTransform.distanceMeters(
          lat,
          lon,
          recoveredWgs[0],
          recoveredWgs[1],
        ),
        lessThan(2.0),
      );

      final gcj = CoordTransform.wgs84ToGcj02(lat, lon);
      final bdFromGcj = CoordTransform.gcj02ToBd09(gcj[0], gcj[1]);
      final recoveredGcj = CoordTransform.bd09ToGcj02(
        bdFromGcj[0],
        bdFromGcj[1],
      );
      expect(
        CoordTransform.distanceMeters(
          gcj[0],
          gcj[1],
          recoveredGcj[0],
          recoveredGcj[1],
        ),
        lessThan(2.0),
      );
    });

    test('BD-09 conversion leaves coordinates outside China unchanged', () {
      expect(
        CoordTransform.bd09ToWgs84(51.5074, -0.1278),
        equals([51.5074, -0.1278]),
      );
      expect(
        CoordTransform.wgs84ToBd09(40.7128, -74.0060),
        equals([40.7128, -74.0060]),
      );
    });
  });

  group('CampusLocationTransfer JSON export / import', () {
    test('exportJson converts mixed CRS favorites to wgs84 and round-trips cleanly', () async {
      final store = InMemoryKeyValueStore();
      final sourceController = LocationManagerController(
        storage: LocationStorage(store: store),
      );

      const wgsLat = 22.5359;
      const wgsLon = 113.9314;
      final gcj = CoordTransform.wgs84ToGcj02(wgsLat, wgsLon);

      await sourceController.addFavorite(
        name: '致理楼L1-307',
        address: '深圳大学粤海校区',
        latitude: wgsLat,
        longitude: wgsLon,
        crs: CoordinateSystem.wgs84,
      );
      await sourceController.addFavorite(
        name: '汇文楼H3-203',
        address: '火星坐标点',
        latitude: gcj[0],
        longitude: gcj[1],
        crs: CoordinateSystem.gcj02,
      );

      final exported = CampusLocationTransfer.exportJson(
        sourceController.favorites.toList(),
        exportedAt: DateTime.utc(2026, 12, 23, 8, 0),
      );
      final decoded = jsonDecode(exported) as Map<String, dynamic>;
      expect(decoded['format'], CampusLocationTransfer.formatTag);
      expect(decoded['exportedAt'], '2026-12-23T08:00:00.000Z');
      final locations = decoded['locations'] as List;
      expect(locations, hasLength(2));
      for (final item in locations) {
        expect((item as Map)['crs'], 'wgs84');
      }

      // Import into fresh controller and verify coordinates match WGS-84.
      final targetStore = InMemoryKeyValueStore();
      final targetController = LocationManagerController(
        storage: LocationStorage(store: targetStore),
      );
      final roomStore = RoomLocationStore(store: targetStore, scope: 'szu');

      final importResult = await CampusLocationTransfer.importIntoController(
        rawJson: exported,
        controller: targetController,
        roomStore: roomStore,
      );
      expect(importResult.added, 2);
      expect(importResult.skippedDuplicates, 0);
      expect(importResult.skippedInvalid, 0);
      expect(importResult.seededRooms, 2);
      expect(targetController.favorites, hasLength(2));

      final huiwen = targetController.findMatchingFavorite('汇文楼H3-203')!;
      expect(huiwen.crs, CoordinateSystem.wgs84);
      expect(
        CoordTransform.distanceMeters(
          huiwen.latitude,
          huiwen.longitude,
          wgsLat,
          wgsLon,
        ),
        lessThan(2.0),
      );
      expect(roomStore.load('致理楼L1-307'), isNotNull);
    });

    test('parseJson converts wgs84, gcj02, and bd09 to wgs84 and skips malformed entries', () {
      const trueLat = 22.5307;
      const trueLon = 113.9348;
      final gcj = CoordTransform.wgs84ToGcj02(trueLat, trueLon);
      final bd = CoordTransform.wgs84ToBd09(trueLat, trueLon);

      final payload = jsonEncode({
        'format': 'campus_locations_v1',
        'exportedAt': '2026-12-23T08:00:00Z',
        'locations': [
          {
            'name': 'WGS教室',
            'address': '地址1',
            'latitude': trueLat,
            'longitude': trueLon,
            'crs': 'wgs84',
          },
          {
            'name': 'GCJ教室',
            'address': '地址2',
            'latitude': gcj[0],
            'longitude': gcj[1],
            'crs': 'GCJ-02',
          },
          {
            'name': 'BD教室',
            'address': '地址3',
            'latitude': bd[0],
            'longitude': bd[1],
            'crs': 'bd09',
          },
          // In-file duplicate by normalized name
          {
            'name': 'wgs 教室',
            'address': '重复',
            'latitude': trueLat,
            'longitude': trueLon,
            'crs': 'wgs84',
          },
          // Invalid entries
          {'name': '', 'latitude': 22.5, 'longitude': 113.9, 'crs': 'wgs84'},
          {'name': '越界点', 'latitude': 99.0, 'longitude': 113.9, 'crs': 'wgs84'},
          {'name': '零点占位', 'latitude': 0.0, 'longitude': 0.0, 'crs': 'wgs84'},
          {'name': '非有限数', 'latitude': 'NaN', 'longitude': '113.9', 'crs': 'wgs84'},
          {'name': '无穷大', 'latitude': 'Infinity', 'longitude': '113.9', 'crs': 'wgs84'},
          {'name': '未知坐标系', 'latitude': 22.5, 'longitude': 113.9, 'crs': 'mars99'},
          'not_a_map',
        ],
      });

      final parsed = CampusLocationTransfer.parseJson(payload);
      expect(parsed.entries, hasLength(3));
      expect(parsed.skippedDuplicateInFile, 1);
      expect(parsed.skippedInvalid, 7);

      for (final entry in parsed.entries) {
        expect(
          CoordTransform.distanceMeters(
            entry.latitude,
            entry.longitude,
            trueLat,
            trueLon,
          ),
          lessThan(2.0),
          reason: 'Entry ${entry.name} should convert accurately to WGS-84',
        );
      }
    });

    test('parseJson rejects malformed JSON, wrong format, and missing locations', () {
      expect(
        () => CampusLocationTransfer.parseJson(''),
        throwsA(isA<CampusLocationTransferException>()),
      );
      expect(
        () => CampusLocationTransfer.parseJson('{invalid'),
        throwsA(isA<CampusLocationTransferException>()),
      );
      expect(
        () => CampusLocationTransfer.parseJson('[]'),
        throwsA(isA<CampusLocationTransferException>()),
      );
      expect(
        () => CampusLocationTransfer.parseJson(
          jsonEncode({'format': 'other_v1', 'locations': []}),
        ),
        throwsA(isA<CampusLocationTransferException>()),
      );
      expect(
        () => CampusLocationTransfer.parseJson(
          jsonEncode({'format': 'campus_locations_v1'}),
        ),
        throwsA(isA<CampusLocationTransferException>()),
      );
    });

    test('importIntoController deduplicates against existing favorites without overwriting', () async {
      final store = InMemoryKeyValueStore();
      final controller = LocationManagerController(
        storage: LocationStorage(store: store),
      );
      final existing = await controller.addFavorite(
        name: '致理楼L1-307',
        address: '手动精修地址',
        latitude: 22.5310,
        longitude: 113.9350,
        isPinned: true,
      );

      final raw = jsonEncode({
        'format': 'campus_locations_v1',
        'locations': [
          {
            'name': '致理楼 L1-307',
            'address': '导入地址',
            'latitude': 22.5300,
            'longitude': 113.9340,
            'crs': 'wgs84',
          },
          {
            'name': '致理楼L1-308',
            'address': '同楼不同教室',
            'latitude': 22.5310,
            'longitude': 113.9350,
            'crs': 'wgs84',
          },
        ],
      });

      final result = await CampusLocationTransfer.importIntoController(
        rawJson: raw,
        controller: controller,
      );
      expect(result.added, 1);
      expect(result.skippedDuplicates, 1);
      expect(controller.favorites, hasLength(2));

      // Existing favorite was preserved untouched.
      final kept = controller.favorites.firstWhere((e) => e.id == existing.id);
      expect(kept.address, '手动精修地址');
      expect(kept.isPinned, isTrue);
      expect(kept.latitude, 22.5310);
    });
  });

  group('extractUniqueTimetableRooms & batchResolveTimetableRooms', () {
    test('extracts deduplicated non-empty rooms and resolves only missing ones', () async {
      final planner = Planner()
        ..put(
          Lesson(
            'l1',
            'tc:1',
            '高数',
            '致理楼L1-307',
            '1–2 节',
            DateTime(2026, 12, 22, 8, 0),
            DateTime(2026, 12, 22, 9, 40),
          ),
        )
        ..put(
          Lesson(
            'l2',
            'tc:1',
            '高数',
            ' 致理楼 L1-307 ',
            '1–2 节',
            DateTime(2026, 12, 24, 8, 0),
            DateTime(2026, 12, 24, 9, 40),
          ),
        )
        ..put(
          Lesson(
            'l3',
            'tc:2',
            '线代',
            '汇文楼H3-203',
            '3–4 节',
            DateTime(2026, 12, 22, 10, 0),
            DateTime(2026, 12, 22, 11, 40),
          ),
        )
        ..put(
          Lesson(
            'l4',
            'tc:3',
            '网课',
            '   ',
            '5–6 节',
            DateTime(2026, 12, 22, 14, 0),
            DateTime(2026, 12, 22, 15, 40),
          ),
        )
        ..put(
          Lesson(
            'l5',
            'tc:4',
            '未知课',
            '不存在教学楼999',
            '7–8 节',
            DateTime(2026, 12, 22, 16, 0),
            DateTime(2026, 12, 22, 17, 40),
          ),
        );

      final rooms = extractUniqueTimetableRooms(planner);
      expect(rooms, ['致理楼L1-307', '汇文楼H3-203', '不存在教学楼999']);

      final mem = InMemoryKeyValueStore();
      final controller = LocationManagerController(
        storage: LocationStorage(store: mem),
      );
      final roomStore = RoomLocationStore(store: mem, scope: 'szu');

      // Pre-seed 致理楼L1-307 in favorites so it gets skipped without online lookup.
      await controller.addFavorite(
        name: '致理楼L1-307',
        latitude: 22.5307,
        longitude: 113.9348,
      );

      final adapter = _MockHttpClientAdapter((options) async {
        final q = options.queryParameters['q']?.toString() ?? '';
        if (options.path == PlaceSearchService.nominatimEndpoint &&
            q.contains('汇文楼')) {
          return _jsonResponse([
            {
              'lat': '22.5341',
              'lon': '113.9322',
              'name': '汇文楼H3',
              'display_name': '汇文楼H3, 深圳大学',
            },
          ]);
        }
        return _jsonResponse(
          options.path == PlaceSearchService.photonEndpoint
              ? {'type': 'FeatureCollection', 'features': const <dynamic>[]}
              : const <dynamic>[],
        );
      });

      final service = PlaceSearchService(
        dio: Dio()..httpClientAdapter = adapter,
        store: InMemoryKeyValueStore(),
        nativeGeocoder: (_) async => const <Location>[],
      );

      final result = await batchResolveTimetableRooms(
        rooms: rooms,
        controller: controller,
        roomStore: roomStore,
        searchService: service,
        throttleDelay: Duration.zero,
      );

      expect(result.total, 3);
      expect(result.skippedExisting, 1);
      expect(result.resolved, 1);
      expect(result.unresolvedRooms, ['不存在教学楼999']);
      expect(result.cancelled, isFalse);

      // Both favorites and roomStore now have 汇文楼H3-203, and 致理楼L1-307 was synced to roomStore.
      expect(controller.findMatchingFavorite('汇文楼H3-203'), isNotNull);
      expect(roomStore.load('汇文楼H3-203'), isNotNull);
      expect(roomStore.load('致理楼L1-307'), isNotNull);

      service.dispose();
    });
  });
}
