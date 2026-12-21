import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/tronclass/location/location_storage.dart';
import 'package:tronclass/tronclass/location/place_search_service.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';

typedef _MockRequestHandler = Future<ResponseBody> Function(RequestOptions options);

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

SavedLocation _fav({
  required String id,
  required String name,
  String address = '',
  double latitude = 25.2854,
  double longitude = 110.3290,
  CoordinateSystem crs = CoordinateSystem.wgs84,
  bool isPinned = false,
  DateTime? updatedAt,
}) {
  final ts = updatedAt ?? DateTime.utc(2026, 1, 1);
  return SavedLocation(
    id: id,
    name: name,
    address: address,
    latitude: latitude,
    longitude: longitude,
    crs: crs,
    isPinned: isPinned,
    createdAt: ts,
    updatedAt: ts,
  );
}

void main() {
  group('PlaceSearchService.tryParseCoordinateQuery', () {
    test('parses ASCII comma, Chinese comma, whitespace, semicolon, parentheses, and negative coords', () {
      final validCases = <String, (double, double)>{
        '25.2854, 110.3290': (25.2854, 110.3290),
        '25.2854，110.3290': (25.2854, 110.3290),
        '25.2854 110.3290': (25.2854, 110.3290),
        '25.2854   110.3290': (25.2854, 110.3290),
        '25.2854; 110.3290': (25.2854, 110.3290),
        '25.2854；110.3290': (25.2854, 110.3290),
        '(25.2854, 110.3290)': (25.2854, 110.3290),
        '（25.2854，110.3290）': (25.2854, 110.3290),
        '-33.8688, 151.2093': (-33.8688, 151.2093),
        '40.7128, -74.0060': (40.7128, -74.0060),
        '+25.2854, +110.3290': (25.2854, 110.3290),
      };

      for (final entry in validCases.entries) {
        final result = PlaceSearchService.tryParseCoordinateQuery(entry.key);
        expect(result, isNotNull, reason: 'Failed to parse: ${entry.key}');
        expect(result!.latitude, closeTo(entry.value.$1, 1e-9));
        expect(result.longitude, closeTo(entry.value.$2, 1e-9));
        expect(result.source, equals(PlaceSearchSource.coordinate));
      }
    });

    test('rejects out-of-range coordinates and non-numeric inputs', () {
      const invalidCases = <String>[
        '95, 110',
        '-91, 110',
        '25, 181',
        '25, -181',
        '桂林电子科技大学',
        '25.2854, abc',
        '',
        '   ',
        '25.2854',
        '25.2854, 110.3290, 50',
      ];

      for (final input in invalidCases) {
        expect(
          PlaceSearchService.tryParseCoordinateQuery(input),
          isNull,
          reason: 'Should reject: $input',
        );
      }
    });
  });

  group('PlaceSearchService.matchFavorites', () {
    test('matches case-insensitively on name and address with pinned-first and relevance ranking', () {
      final favorites = <SavedLocation>[
        _fav(
          id: 'addr_match',
          name: '东区食堂',
          address: 'GUET Library East',
          isPinned: false,
        ),
        _fav(
          id: 'contains_name',
          name: 'Old Library Hall',
          address: 'West Campus',
          isPinned: false,
        ),
        _fav(
          id: 'prefix_name',
          name: 'Library Annex',
          address: 'North',
          isPinned: false,
        ),
        _fav(
          id: 'exact_name',
          name: 'Library',
          address: 'Center',
          isPinned: false,
        ),
        _fav(
          id: 'pinned_addr',
          name: '一号楼',
          address: 'Near library gate',
          isPinned: true,
        ),
        _fav(
          id: 'unrelated',
          name: '体育馆',
          address: '运动场',
          isPinned: true,
        ),
      ];

      final results = PlaceSearchService.matchFavorites('LIBRARY', favorites);
      expect(
        results.map((r) => r.favoriteId).toList(),
        equals([
          'pinned_addr',
          'exact_name',
          'prefix_name',
          'contains_name',
          'addr_match',
        ]),
      );
      expect(
        results.every((r) => r.source == PlaceSearchSource.favorite),
        isTrue,
      );
    });
  });

  group('PlaceSearchService.parseNominatimResponse', () {
    test('parses valid list, formats address, and skips malformed entries safely', () {
      final raw = [
        {
          'name': '桂林电子科技大学',
          'display_name': '桂林电子科技大学, 金鸡路, 七星区, 桂林市, 广西壮族自治区, 中国',
          'lat': '25.285400',
          'lon': '110.329000',
          'address': {
            'state': '广西壮族自治区',
            'city': '桂林市',
            'city_district': '七星区',
            'road': '金鸡路',
            'house_number': '1号',
          },
        },
        {
          // Missing name -> should fall back to first segment of display_name
          'display_name': '花江图书馆, 灵川县, 桂林市',
          'lat': 25.3123,
          'lon': 110.4123,
        },
        // Malformed items to skip
        'not_a_map',
        {'name': 'Missing lon', 'lat': '25.0'},
        {'name': 'Out of range', 'lat': '99.0', 'lon': '110.0'},
      ];

      final results = PlaceSearchService.parseNominatimResponse(
        raw,
        nearLat: 25.2854,
        nearLon: 110.3290,
      );

      expect(results.length, equals(2));
      expect(results[0].name, equals('桂林电子科技大学'));
      expect(results[0].address, equals('广西壮族自治区 · 桂林市 · 七星区 · 金鸡路 1号'));
      expect(results[0].latitude, closeTo(25.2854, 1e-6));
      expect(results[0].longitude, closeTo(110.3290, 1e-6));
      expect(results[0].source, equals(PlaceSearchSource.nominatim));
      expect(results[0].distanceMeters, closeTo(0.0, 1e-6));

      expect(results[1].name, equals('花江图书馆'));
      expect(results[1].address, equals('灵川县, 桂林市'));
    });
  });

  group('PlaceSearchService.parsePhotonResponse', () {
    test('maps GeoJSON [lon, lat] to latitude=coords[1] and longitude=coords[0]', () {
      final geoJson = {
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'geometry': {
              'type': 'Point',
              // GeoJSON order is strictly [longitude, latitude]
              'coordinates': [110.3290, 25.2854],
            },
            'properties': {
              'name': '花江校区图书馆',
              'state': '广西壮族自治区',
              'city': '桂林市',
              'district': '灵川县',
              'street': '金鸡路',
              'housenumber': '1号',
            },
          },
          // Malformed features skipped safely
          {'type': 'Feature', 'geometry': null},
          {
            'type': 'Feature',
            'geometry': {'type': 'Point', 'coordinates': [110.0]},
          },
          {
            'type': 'Feature',
            'geometry': {'type': 'Point', 'coordinates': [200.0, 25.0]},
          },
        ],
      };

      final results = PlaceSearchService.parsePhotonResponse(geoJson);
      expect(results.length, equals(1));
      expect(results.first.name, equals('花江校区图书馆'));
      expect(results.first.latitude, closeTo(25.2854, 1e-9));
      expect(results.first.longitude, closeTo(110.3290, 1e-9));
      expect(results.first.address, equals('广西壮族自治区 · 桂林市 · 灵川县 · 金鸡路 1号'));
      expect(results.first.source, equals(PlaceSearchSource.photon));
    });
  });

  group('PlaceSearchService.search multi-source waterfall', () {
    test('Nominatim success with >=3 results skips Photon and nativeGeocoder', () async {
      final adapter = _MockHttpClientAdapter((options) async {
        expect(options.path, equals(PlaceSearchService.nominatimEndpoint));
        expect(options.queryParameters['viewbox'], isNotNull);
        return _jsonResponse([
          {'name': '教学楼1', 'lat': '25.2850', 'lon': '110.3290'},
          {'name': '教学楼2', 'lat': '25.2900', 'lon': '110.3350'},
          {'name': '教学楼3', 'lat': '25.2950', 'lon': '110.3400'},
        ]);
      });

      var nativeCalled = false;
      final dio = Dio()..httpClientAdapter = adapter;
      final service = PlaceSearchService(
        dio: dio,
        store: InMemoryKeyValueStore(),
        nativeGeocoder: (_) async {
          nativeCalled = true;
          return const <Location>[];
        },
      );

      final outcome = await service.search(
        '教学楼',
        nearLat: 25.2854,
        nearLon: 110.3290,
      );

      expect(outcome.onlineSucceeded, isTrue);
      expect(outcome.warningMessage, isNull);
      expect(outcome.results.length, equals(3));
      expect(adapter.recordedRequests.length, equals(1));
      expect(nativeCalled, isFalse);
    });

    test('Nominatim failure falls back to Photon', () async {
      final adapter = _MockHttpClientAdapter((options) async {
        if (options.path == PlaceSearchService.nominatimEndpoint) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionTimeout,
          );
        }
        expect(options.path, equals(PlaceSearchService.photonEndpoint));
        return _jsonResponse({
          'type': 'FeatureCollection',
          'features': [
            {
              'type': 'Feature',
              'geometry': {
                'type': 'Point',
                'coordinates': [118.0894, 24.4798],
              },
              'properties': {'name': '厦门大学', 'city': '厦门市'},
            },
          ],
        });
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final service = PlaceSearchService(
        dio: dio,
        store: InMemoryKeyValueStore(),
        nativeGeocoder: (_) async => const <Location>[],
      );

      final outcome = await service.search('厦门大学');

      expect(outcome.onlineSucceeded, isTrue);
      expect(outcome.warningMessage, isNull);
      expect(outcome.results.length, equals(1));
      expect(outcome.results.first.source, equals(PlaceSearchSource.photon));
      expect(outcome.results.first.latitude, closeTo(24.4798, 1e-6));
      expect(outcome.results.first.longitude, closeTo(118.0894, 1e-6));
      expect(adapter.recordedRequests.length, equals(2));
    });

    test('both OSM endpoints fail -> falls back to nativeGeocoder', () async {
      final adapter = _MockHttpClientAdapter((options) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final service = PlaceSearchService(
        dio: dio,
        store: InMemoryKeyValueStore(),
        nativeGeocoder: (query) async => [
          Location(
            latitude: 39.9042,
            longitude: 116.4074,
            timestamp: DateTime.utc(2026, 1, 1),
          ),
        ],
      );

      final outcome = await service.search('天安门');

      expect(outcome.onlineSucceeded, isTrue);
      expect(outcome.warningMessage, isNull);
      expect(outcome.results.length, equals(1));
      expect(
        outcome.results.first.source,
        equals(PlaceSearchSource.nativeGeocoder),
      );
      expect(outcome.results.first.name, equals('天安门'));
      expect(outcome.results.first.latitude, closeTo(39.9042, 1e-6));
      expect(adapter.recordedRequests.length, equals(2));
    });

    test('all online providers fail -> returns local favorites + non-null warningMessage', () async {
      final adapter = _MockHttpClientAdapter((options) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final service = PlaceSearchService(
        dio: dio,
        store: InMemoryKeyValueStore(),
        nativeGeocoder: (_) async => throw Exception('offline'),
      );

      final outcome = await service.search(
        '图书馆',
        favorites: [
          _fav(id: 'f1', name: '花江图书馆', address: '灵川县'),
        ],
      );

      expect(outcome.onlineSucceeded, isFalse);
      expect(outcome.warningMessage, isNotNull);
      expect(outcome.warningMessage, isNotEmpty);
      expect(outcome.results.length, equals(1));
      expect(outcome.results.first.source, equals(PlaceSearchSource.favorite));
      expect(outcome.results.first.favoriteId, equals('f1'));
    });

    test('pure coordinate query skips network and nativeGeocoder completely', () async {
      final adapter = _MockHttpClientAdapter((options) async {
        fail('Network should not be called for pure coordinate queries');
      });

      var nativeCalled = false;
      final dio = Dio()..httpClientAdapter = adapter;
      final service = PlaceSearchService(
        dio: dio,
        store: InMemoryKeyValueStore(),
        nativeGeocoder: (_) async {
          nativeCalled = true;
          return const <Location>[];
        },
      );

      final outcome = await service.search('25.2854, 110.3290');

      expect(adapter.recordedRequests, isEmpty);
      expect(nativeCalled, isFalse);
      expect(outcome.onlineSucceeded, isTrue);
      expect(outcome.warningMessage, isNull);
      expect(outcome.results.length, equals(1));
      expect(outcome.results.first.source, equals(PlaceSearchSource.coordinate));
      expect(outcome.results.first.latitude, closeTo(25.2854, 1e-6));
      expect(outcome.results.first.longitude, closeTo(110.3290, 1e-6));
    });

    test('deduplicates nearby duplicate results across favorites, Nominatim, and Photon', () async {
      final adapter = _MockHttpClientAdapter((options) async {
        if (options.path == PlaceSearchService.nominatimEndpoint) {
          return _jsonResponse([
            // Very close (~5m) to favorite -> should be dropped in favor of favorite
            {'name': '花江图书馆', 'lat': '25.28544', 'lon': '110.32902'},
            // Unique remote POI
            {'name': '金鸡岭图书馆', 'lat': '25.28000', 'lon': '110.30000'},
          ]);
        }
        // Photon supplements because Nominatim returned < 3 items
        return _jsonResponse({
          'type': 'FeatureCollection',
          'features': [
            {
              'type': 'Feature',
              'geometry': {
                'type': 'Point',
                // Near duplicate (~10m) of 金鸡岭图书馆
                'coordinates': [110.30005, 25.28005],
              },
              'properties': {'name': '金鸡岭图书馆'},
            },
            {
              'type': 'Feature',
              'geometry': {
                'type': 'Point',
                'coordinates': [110.35000, 25.31000],
              },
              'properties': {'name': '尧山图书馆'},
            },
          ],
        });
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final service = PlaceSearchService(
        dio: dio,
        store: InMemoryKeyValueStore(),
      );

      final outcome = await service.search(
        '图书馆',
        favorites: [
          _fav(
            id: 'fav_lib',
            name: '花江图书馆',
            latitude: 25.2854,
            longitude: 110.3290,
          ),
        ],
      );

      expect(outcome.results.length, equals(3));
      expect(outcome.results[0].source, equals(PlaceSearchSource.favorite));
      expect(outcome.results[0].name, equals('花江图书馆'));
      expect(outcome.results[1].source, equals(PlaceSearchSource.nominatim));
      expect(outcome.results[1].name, equals('金鸡岭图书馆'));
      expect(outcome.results[2].source, equals(PlaceSearchSource.photon));
      expect(outcome.results[2].name, equals('尧山图书馆'));
    });
  });

  group('PlaceSearchService search history', () {
    late PlaceSearchService service;

    setUp(() {
      service = PlaceSearchService(
        dio: Dio(),
        store: InMemoryKeyValueStore(),
      );
    });

    test('addHistory deduplicates case-insensitively and moves item to front', () async {
      await service.addHistory('GUET');
      await service.addHistory('Library');
      await service.addHistory('  guet  ');
      await service.addHistory('   '); // ignored

      expect(service.loadHistory(), equals(['guet', 'Library']));
    });

    test('addHistory enforces max 10 cap', () async {
      for (int i = 1; i <= 12; i++) {
        await service.addHistory('Place $i');
      }

      final history = service.loadHistory();
      expect(history.length, equals(PlaceSearchService.maxHistoryCount));
      expect(history.first, equals('Place 12'));
      expect(history.last, equals('Place 3'));
    });

    test('removeHistory and clearHistory update stored history', () async {
      await service.addHistory('Alpha');
      await service.addHistory('Beta');
      await service.addHistory('Gamma');

      await service.removeHistory('BETA');
      expect(service.loadHistory(), equals(['Gamma', 'Alpha']));

      await service.clearHistory();
      expect(service.loadHistory(), isEmpty);
    });
  });
}
