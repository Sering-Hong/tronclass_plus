import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tronclass/data/get_storage.dart';
import 'package:tronclass/tronclass/location/device_location_service.dart';
import 'package:tronclass/tronclass/location/location_manager_controller.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/tronclass/location/location_storage.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';
import 'package:tronclass/utils/coord_transform.dart';

SavedLocation _makeLocation({
  String id = 'loc_1',
  String name = '花江图书馆',
  String address = '广西桂林市灵川县桂林电子科技大学',
  double latitude = 25.2854,
  double longitude = 110.3290,
  double accuracy = 25.0,
  CoordinateSystem crs = CoordinateSystem.wgs84,
  bool isPinned = false,
  DateTime? createdAt,
  DateTime? updatedAt,
}) {
  final created = createdAt ?? DateTime.utc(2026, 1, 1, 8, 0);
  final updated = updatedAt ?? created;
  return SavedLocation(
    id: id,
    name: name,
    address: address,
    latitude: latitude,
    longitude: longitude,
    accuracy: accuracy,
    crs: crs,
    isPinned: isPinned,
    createdAt: created,
    updatedAt: updated,
  );
}

void main() {
  group('SavedLocation serialization', () {
    test('toJson / fromJson round-trip preserves all fields', () {
      final original = _makeLocation(
        id: 'fav_42',
        name: '第一教学楼 302',
        address: '花江校区东区',
        latitude: 25.312345,
        longitude: 110.412345,
        accuracy: 18.5,
        crs: CoordinateSystem.gcj02,
        isPinned: true,
        createdAt: DateTime.utc(2026, 3, 1, 9, 30),
        updatedAt: DateTime.utc(2026, 3, 2, 14, 15),
      );

      final parsed = SavedLocation.fromJson(original.toJson());
      expect(parsed, isNotNull);
      expect(parsed, equals(original));
    });

    test('fromJson rejects invalid lat/lon, NaN, infinity, and empty id', () {
      final invalidPayloads = <Map<String, dynamic>>[
        {'id': '', 'latitude': 25.0, 'longitude': 110.0},
        {'id': '   ', 'latitude': 25.0, 'longitude': 110.0},
        {'latitude': 25.0, 'longitude': 110.0},
        {'id': 'a', 'latitude': 90.1, 'longitude': 110.0},
        {'id': 'a', 'latitude': -90.1, 'longitude': 110.0},
        {'id': 'a', 'latitude': 25.0, 'longitude': 180.1},
        {'id': 'a', 'latitude': 25.0, 'longitude': -180.1},
        {'id': 'a', 'latitude': double.nan, 'longitude': 110.0},
        {'id': 'a', 'latitude': 25.0, 'longitude': double.nan},
        {'id': 'a', 'latitude': double.infinity, 'longitude': 110.0},
        {'id': 'a', 'latitude': 25.0, 'longitude': double.negativeInfinity},
        {'id': 'a', 'latitude': 'NaN', 'longitude': '110.0'},
        {'id': 'a', 'latitude': 'abc', 'longitude': 110.0},
        {'id': 'a', 'latitude': null, 'longitude': 110.0},
      ];

      for (final payload in invalidPayloads) {
        expect(
          SavedLocation.fromJson(payload),
          isNull,
          reason: 'Should reject payload: $payload',
        );
      }
    });

    test('fromJson falls back safely when optional fields are missing or odd', () {
      final parsed = SavedLocation.fromJson({
        'id': ' minimal_1 ',
        'latitude': '25.2854',
        'longitude': '110.3290',
        'accuracy': -10,
        'crs': 'GCJ-02',
      });

      expect(parsed, isNotNull);
      expect(parsed!.id, equals('minimal_1'));
      expect(parsed.name, equals('未命名位置'));
      expect(parsed.address, equals(''));
      expect(parsed.latitude, equals(25.2854));
      expect(parsed.longitude, equals(110.3290));
      expect(parsed.accuracy, equals(30.0));
      expect(parsed.crs, equals(CoordinateSystem.gcj02));
      expect(parsed.isPinned, isFalse);
      expect(parsed.createdAt, equals(DateTime.fromMillisecondsSinceEpoch(0)));
      expect(parsed.updatedAt, equals(parsed.createdAt));
    });

    test('fromJson clamps huge accuracy and parses unknown CRS as wgs84', () {
      final parsed = SavedLocation.fromJson({
        'id': 'loc_clamp',
        'name': 'Test',
        'latitude': 25.0,
        'longitude': 110.0,
        'accuracy': 999999.0,
        'crs': 'BD09',
        'createdAt': 1700000000000,
      });

      expect(parsed, isNotNull);
      expect(parsed!.accuracy, equals(100000.0));
      expect(parsed.crs, equals(CoordinateSystem.wgs84));
      expect(
        parsed.createdAt,
        equals(DateTime.fromMillisecondsSinceEpoch(1700000000000)),
      );
      expect(parsed.updatedAt, equals(parsed.createdAt));
    });
  });

  group('ActiveLocationConfig serialization', () {
    test('toJson / fromJson round-trip preserves all fields', () {
      final custom = _makeLocation(id: 'custom_location', name: '临时点');
      final lastReal = _makeLocation(
        id: 'current_gps',
        name: '当前位置',
        latitude: 24.4798,
        longitude: 118.0894,
      );
      final config = ActiveLocationConfig(
        mode: LocationMode.preset,
        selectedFavoriteId: 'fav_1',
        customLocation: custom,
        lastRealLocation: lastReal,
      );

      final parsed = ActiveLocationConfig.fromJson(config.toJson());
      expect(parsed, equals(config));
    });

    test('fromJson handles empty and corrupt maps (old .tcbak compatibility)', () {
      final fromEmpty = ActiveLocationConfig.fromJson(<String, dynamic>{});
      expect(fromEmpty.mode, equals(LocationMode.pickOnRollcall));
      expect(fromEmpty.selectedFavoriteId, isNull);
      expect(fromEmpty.customLocation, isNull);
      expect(fromEmpty.lastRealLocation, isNull);

      final fromCorrupt = ActiveLocationConfig.fromJson(<String, dynamic>{
        'mode': 'unknown_legacy_mode',
        'selectedFavoriteId': '   ',
        'customLocation': {'id': 'bad', 'latitude': 999, 'longitude': 0},
        'lastRealLocation': 'not_a_map',
      });
      expect(fromCorrupt.mode, equals(LocationMode.pickOnRollcall));
      expect(fromCorrupt.selectedFavoriteId, isNull);
      expect(fromCorrupt.customLocation, isNull);
      expect(fromCorrupt.lastRealLocation, isNull);
    });
  });

  group('LocationStorage with InMemoryKeyValueStore', () {
    test('saves and loads favorites sorted pinned-first then updatedAt desc', () async {
      final store = InMemoryKeyValueStore();
      final storage = LocationStorage(store: store);

      final olderUnpinned = _makeLocation(
        id: 'u1',
        name: 'Older Unpinned',
        isPinned: false,
        updatedAt: DateTime.utc(2026, 1, 1),
      );
      final newerUnpinned = _makeLocation(
        id: 'u2',
        name: 'Newer Unpinned',
        isPinned: false,
        updatedAt: DateTime.utc(2026, 1, 5),
      );
      final olderPinned = _makeLocation(
        id: 'p1',
        name: 'Older Pinned',
        isPinned: true,
        updatedAt: DateTime.utc(2026, 1, 2),
      );
      final newerPinned = _makeLocation(
        id: 'p2',
        name: 'Newer Pinned',
        isPinned: true,
        updatedAt: DateTime.utc(2026, 1, 4),
      );

      await storage.saveFavorites([
        olderUnpinned,
        newerUnpinned,
        olderPinned,
        newerPinned,
      ]);

      final loaded = storage.loadFavorites();
      expect(loaded.map((e) => e.id).toList(), equals(['p2', 'p1', 'u2', 'u1']));
    });

    test('loadFavorites skips corrupt entries and duplicate IDs', () {
      final valid = _makeLocation(id: 'dup_id', name: 'First').toJson();
      final duplicate = _makeLocation(id: 'dup_id', name: 'Second').toJson();
      final store = InMemoryKeyValueStore({
        GetStorageKeys.savedLocations: [
          'corrupt_string',
          {'id': 'bad_coords', 'latitude': 120.0, 'longitude': 110.0},
          valid,
          duplicate,
        ],
      });
      final storage = LocationStorage(store: store);

      final loaded = storage.loadFavorites();
      expect(loaded.length, equals(1));
      expect(loaded.first.name, equals('First'));
    });

    test('loadFavorites and loadConfig recover gracefully from wrong storage types', () {
      final store = InMemoryKeyValueStore({
        GetStorageKeys.savedLocations: 'not_a_list',
        GetStorageKeys.activeLocationConfig: 12345,
      });
      final storage = LocationStorage(store: store);

      expect(storage.loadFavorites(), isEmpty);
      expect(storage.loadConfig(), equals(const ActiveLocationConfig()));
    });

    test('generateId produces unique non-empty IDs across rapid calls', () {
      final storage = LocationStorage(store: InMemoryKeyValueStore());
      final ids = List<String>.generate(200, (_) => storage.generateId());

      expect(ids.toSet().length, equals(200));
      expect(ids.every((id) => id.startsWith('loc_')), isTrue);
    });
  });

  group('LocationManagerController', () {
    late InMemoryKeyValueStore store;
    late LocationStorage storage;

    setUp(() {
      store = InMemoryKeyValueStore();
      storage = LocationStorage(store: store);
    });

    test('initial state defaults to pickOnRollcall with empty favorites', () {
      final controller = LocationManagerController(storage: storage);

      expect(controller.mode, equals(LocationMode.pickOnRollcall));
      expect(controller.favorites, isEmpty);
      expect(controller.selectedFavorite, isNull);
      expect(controller.activeLocation, isNull);
    });

    test('addFavorite with selectAfterSave=true switches to preset & selects it', () async {
      final controller = LocationManagerController(storage: storage);

      final saved = await controller.addFavorite(
        name: '  一教 302  ',
        address: ' 花江校区 ',
        latitude: 25.2854,
        longitude: 110.3290,
        selectAfterSave: true,
      );

      expect(saved.name, equals('一教 302'));
      expect(saved.address, equals('花江校区'));
      expect(controller.mode, equals(LocationMode.preset));
      expect(controller.selectedFavorite?.id, equals(saved.id));
      expect(controller.activeLocation?.id, equals(saved.id));

      // Verify persisted across a fresh controller reading the same store.
      final reloaded = LocationManagerController(storage: storage);
      expect(reloaded.mode, equals(LocationMode.preset));
      expect(reloaded.selectedFavorite?.id, equals(saved.id));
      expect(reloaded.favorites.length, equals(1));
    });

    test('addFavorite rejects invalid coordinates', () async {
      final controller = LocationManagerController(storage: storage);

      await expectLater(
        controller.addFavorite(
          name: 'Invalid',
          latitude: double.nan,
          longitude: 110.0,
        ),
        throwsArgumentError,
      );
      await expectLater(
        controller.addFavorite(
          name: 'Out of range',
          latitude: 95.0,
          longitude: 110.0,
        ),
        throwsArgumentError,
      );
    });

    test('togglePin re-sorts pinned items first', () async {
      final controller = LocationManagerController(storage: storage);

      final first = await controller.addFavorite(
        name: 'First',
        latitude: 25.2854,
        longitude: 110.3290,
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final second = await controller.addFavorite(
        name: 'Second',
        latitude: 25.2860,
        longitude: 110.3300,
      );

      expect(controller.favorites.first.id, equals(second.id));

      await controller.togglePin(first.id);
      expect(controller.favorites.first.id, equals(first.id));
      expect(controller.favorites.first.isPinned, isTrue);

      await controller.togglePin(first.id);
      expect(controller.favorites.first.isPinned, isFalse);
    });

    test('updateFavorite updates name/coords and reflects in selectedFavorite & activeLocation', () async {
      final controller = LocationManagerController(storage: storage);

      final item = await controller.addFavorite(
        name: '旧名称',
        address: '旧地址',
        latitude: 25.2854,
        longitude: 110.3290,
        selectAfterSave: true,
      );

      await controller.updateFavorite(
        item.copyWith(
          name: '新教学楼',
          address: '新校区北门',
          latitude: 24.4798,
          longitude: 118.0894,
          crs: CoordinateSystem.gcj02,
        ),
      );

      expect(controller.selectedFavorite?.name, equals('新教学楼'));
      expect(controller.selectedFavorite?.address, equals('新校区北门'));
      expect(controller.activeLocation?.latitude, equals(24.4798));
      expect(controller.activeLocation?.longitude, equals(118.0894));
      expect(controller.activeLocation?.crs, equals(CoordinateSystem.gcj02));
    });

    test('deleteFavorite of active favorite without customLocation falls back to pickOnRollcall with no dangling ID', () async {
      final controller = LocationManagerController(storage: storage);

      final fav = await controller.addFavorite(
        name: '图书馆',
        latitude: 25.2854,
        longitude: 110.3290,
        selectAfterSave: true,
      );

      await controller.deleteFavorite(fav.id);

      expect(controller.favorites, isEmpty);
      expect(controller.config.value.selectedFavoriteId, isNull);
      expect(controller.selectedFavorite, isNull);
      expect(controller.mode, equals(LocationMode.pickOnRollcall));
      expect(controller.activeLocation, isNull);

      final persistedConfig = storage.loadConfig();
      expect(persistedConfig.selectedFavoriteId, isNull);
      expect(persistedConfig.mode, equals(LocationMode.pickOnRollcall));
    });

    test('deleteFavorite of active favorite with customLocation falls back to customLocation with no dangling ID', () async {
      final controller = LocationManagerController(storage: storage);

      await controller.setCustomLocation(
        const LocationSelectionResult(
          latitude: 31.2304,
          longitude: 121.4737,
          accuracy: 20.0,
          name: '自定义上海点',
        ),
      );
      final fav = await controller.addFavorite(
        name: '桂林图书馆',
        latitude: 25.2854,
        longitude: 110.3290,
        selectAfterSave: true,
      );

      expect(controller.selectedFavorite?.id, equals(fav.id));

      await controller.deleteFavorite(fav.id);

      expect(controller.config.value.selectedFavoriteId, isNull);
      expect(controller.selectedFavorite, isNull);
      expect(controller.mode, equals(LocationMode.preset));
      expect(controller.activeLocation?.name, equals('自定义上海点'));
      expect(controller.activeLocation?.latitude, equals(31.2304));

      final persistedConfig = storage.loadConfig();
      expect(persistedConfig.selectedFavoriteId, isNull);
      expect(persistedConfig.mode, equals(LocationMode.preset));
    });

    test('reload cleans dangling selectedFavoriteId from storage', () async {
      await storage.saveConfig(
        const ActiveLocationConfig(
          mode: LocationMode.preset,
          selectedFavoriteId: 'deleted_or_missing_id',
        ),
      );

      final controller = LocationManagerController(storage: storage);

      expect(controller.config.value.selectedFavoriteId, isNull);
      expect(controller.mode, equals(LocationMode.pickOnRollcall));
    });

    test('setCustomLocation switches to preset, sets customLocation, clears selectedFavoriteId', () async {
      final controller = LocationManagerController(storage: storage);

      final fav = await controller.addFavorite(
        name: '收藏点',
        latitude: 25.2854,
        longitude: 110.3290,
        selectAfterSave: true,
      );
      expect(controller.config.value.selectedFavoriteId, equals(fav.id));

      await controller.setCustomLocation(
        const LocationSelectionResult(
          latitude: 39.9042,
          longitude: 116.4074,
          accuracy: 15.0,
          crs: CoordinateSystem.gcj02,
          name: '天安门',
          address: '北京市东城区',
        ),
      );

      expect(controller.mode, equals(LocationMode.preset));
      expect(controller.config.value.selectedFavoriteId, isNull);
      expect(controller.selectedFavorite, isNull);
      expect(controller.config.value.customLocation?.name, equals('天安门'));
      expect(controller.activeLocation?.latitude, equals(39.9042));
      expect(controller.activeLocation?.crs, equals(CoordinateSystem.gcj02));
    });

    test('useCurrentGps fetches real GPS, caches lastRealLocation, and preserves concurrent mode changes', () async {
      final gpsLoc = _makeLocation(
        id: 'current_gps',
        name: '当前位置',
        address: '花江校区实训楼',
        latitude: 25.2861,
        longitude: 110.3302,
      );

      final completer = Completer<DeviceLocationOutcome>();
      final controller = LocationManagerController(
        storage: storage,
        locationFetcher: ({bool includeAddress = true}) => completer.future,
      );

      final fav = await controller.addFavorite(
        name: '宿舍',
        latitude: 25.2800,
        longitude: 110.3200,
      );

      final pendingGpsFuture = controller.useCurrentGps(fetchNow: true);
      expect(controller.mode, equals(LocationMode.currentGps));
      // Allow _storage.saveConfig microtask to finish before refreshCurrentGps begins.
      await Future<void>.delayed(Duration.zero);
      expect(controller.isLocating.value, isTrue);

      // User switches mode to a favorite while GPS fetch is still in flight.
      await controller.selectFavorite(fav.id);
      expect(controller.mode, equals(LocationMode.preset));
      expect(controller.selectedFavorite?.id, equals(fav.id));

      // Now GPS fetch resolves: mode must NOT revert to currentGps,
      // while lastRealLocation is still cached cleanly.
      completer.complete(DeviceLocationOutcome.success(gpsLoc));
      final outcome = await pendingGpsFuture;

      expect(outcome.isSuccess, isTrue);
      expect(controller.isLocating.value, isFalse);
      expect(controller.mode, equals(LocationMode.preset));
      expect(controller.selectedFavorite?.id, equals(fav.id));
      expect(controller.config.value.lastRealLocation, equals(gpsLoc));
    });

    test('findNearbyFavorite matches accurately across mixed CRS (GCJ-02 saved, WGS-84 queried)', () async {
      final controller = LocationManagerController(storage: storage);

      const wgsLat = 25.2854;
      const wgsLon = 110.3290;
      final gcj = CoordTransform.wgs84ToGcj02(wgsLat, wgsLon);

      final savedGcj = await controller.addFavorite(
        name: '火星坐标收藏',
        latitude: gcj[0],
        longitude: gcj[1],
        crs: CoordinateSystem.gcj02,
      );

      // Query using WGS-84 coordinates of the same physical point.
      final foundFromWgs = controller.findNearbyFavorite(
        wgsLat,
        wgsLon,
        crs: CoordinateSystem.wgs84,
        thresholdMeters: 20.0,
      );
      expect(foundFromWgs?.id, equals(savedGcj.id));

      // Query far away -> null.
      final notFound = controller.findNearbyFavorite(
        25.3000,
        110.3500,
        crs: CoordinateSystem.wgs84,
        thresholdMeters: 20.0,
      );
      expect(notFound, isNull);

      // Reverse direction: saved in WGS-84, queried in GCJ-02.
      final savedWgs = await controller.addFavorite(
        name: 'WGS收藏',
        latitude: 31.2304,
        longitude: 121.4737,
        crs: CoordinateSystem.wgs84,
      );
      final shanghaiGcj = CoordTransform.wgs84ToGcj02(31.2304, 121.4737);
      final foundFromGcj = controller.findNearbyFavorite(
        shanghaiGcj[0],
        shanghaiGcj[1],
        crs: CoordinateSystem.gcj02,
        thresholdMeters: 20.0,
      );
      expect(foundFromGcj?.id, equals(savedWgs.id));
    });

    test('resolveForRollcall handles preset, currentGps (success & failure), and pickOnRollcall', () async {
      var fetchCalls = 0;
      var shouldSucceed = true;
      final gpsLoc = _makeLocation(
        id: 'current_gps',
        name: '当前位置',
        latitude: 22.5431,
        longitude: 114.0579,
      );

      final controller = LocationManagerController(
        storage: storage,
        locationFetcher: ({bool includeAddress = true}) async {
          fetchCalls += 1;
          if (shouldSucceed) {
            return DeviceLocationOutcome.success(gpsLoc);
          }
          return const DeviceLocationOutcome.failure(
            errorType: DeviceLocationErrorType.timeout,
            message: '定位超时',
          );
        },
      );

      // 1. pickOnRollcall -> null without fetching GPS
      expect(await controller.resolveForRollcall(), isNull);
      expect(fetchCalls, equals(0));

      // 2. preset -> returns selected favorite without fetching GPS
      await controller.addFavorite(
        name: '教学楼A',
        address: '南校区',
        latitude: 25.2854,
        longitude: 110.3290,
        crs: CoordinateSystem.gcj02,
        selectAfterSave: true,
      );
      final presetResult = await controller.resolveForRollcall();
      expect(presetResult, isNotNull);
      expect(presetResult!.latitude, equals(25.2854));
      expect(presetResult.longitude, equals(110.3290));
      expect(presetResult.crs, equals(CoordinateSystem.gcj02));
      expect(presetResult.name, equals('教学楼A'));
      expect(fetchCalls, equals(0));

      // 3. currentGps (success) -> fetches live GPS and returns result
      await controller.useCurrentGps(fetchNow: false);
      shouldSucceed = true;
      final gpsSuccess = await controller.resolveForRollcall();
      expect(gpsSuccess, isNotNull);
      expect(gpsSuccess!.latitude, equals(22.5431));
      expect(gpsSuccess.longitude, equals(114.0579));
      expect(fetchCalls, equals(1));

      // 4. currentGps (failure) -> returns null and records lastError
      shouldSucceed = false;
      final gpsFailure = await controller.resolveForRollcall();
      expect(gpsFailure, isNull);
      expect(controller.lastError.value, equals('定位超时'));
      expect(fetchCalls, equals(2));
    });
  });
}
