import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart';
import 'package:tronclass/campus/planner.dart';
import 'package:tronclass/campus/reminder_card.dart';
import 'package:tronclass/tronclass/location/auto_rollcall.dart';
import 'package:tronclass/tronclass/location/location_manager_controller.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/tronclass/location/location_storage.dart';
import 'package:tronclass/tronclass/location/place_search_service.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this._handler);
  final Future<ResponseBody> Function(RequestOptions) _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => _handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  group('Auto-rollcall favorite upsert & active location sync', () {
    test('syncConfirmedRoomLocation saves to RoomLocationStore, adds favorite, and activates it', () async {
      final mem = InMemoryKeyValueStore();
      final controller = LocationManagerController(
        storage: LocationStorage(store: mem),
      );
      final roomStore = RoomLocationStore(store: mem, scope: 'szu');

      const selection = LocationSelectionResult(
        latitude: 22.5307,
        longitude: 113.9348,
        accuracy: 18,
        crs: CoordinateSystem.wgs84,
        name: '致理楼L1-307',
        address: '深圳大学致理楼L1',
      );

      final saved = await syncConfirmedRoomLocation(
        room: '致理楼L1-307',
        selection: selection,
        store: roomStore,
        controller: controller,
        selectAsActive: true,
      );

      expect(saved.name, '致理楼L1-307');
      expect(saved.address, '深圳大学致理楼L1');
      expect(controller.favorites, hasLength(1));
      expect(controller.mode, LocationMode.preset);
      expect(controller.selectedFavorite?.id, saved.id);
      expect(controller.activeLocation?.id, saved.id);
      expect(roomStore.load('致理楼L1-307')?.latitude, 22.5307);
    });

    test('upsertFavoriteLocation deduplicates by normalized name and preserves pin & order', () async {
      final mem = InMemoryKeyValueStore();
      final controller = LocationManagerController(
        storage: LocationStorage(store: mem),
      );

      final pinned = await controller.addFavorite(
        name: '致理楼L1-307',
        address: '旧地址',
        latitude: 22.5307,
        longitude: 113.9348,
        isPinned: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final second = await controller.addFavorite(
        name: '汇文楼H3-203',
        latitude: 22.5340,
        longitude: 113.9320,
      );

      // Upsert with whitespace/punctuation difference -> updates existing pinned item in place
      final updated = await controller.upsertFavoriteLocation(
        name: '致理楼 L1-307',
        address: '深圳大学粤海校区致理楼L1',
        latitude: 22.53075,
        longitude: 113.93485,
        selectAfterSave: true,
      );

      expect(controller.favorites, hasLength(2));
      expect(updated.id, pinned.id);
      expect(updated.isPinned, isTrue);
      expect(updated.createdAt, pinned.createdAt);
      expect(updated.updatedAt, pinned.updatedAt);
      expect(controller.favorites.first.id, pinned.id);
      expect(controller.favorites.last.id, second.id);
      expect(controller.selectedFavorite?.id, pinned.id);
    });

    test('upsertFavoriteLocation merges near-duplicate parenthetical name within 35m but keeps distinct rooms separate', () async {
      final mem = InMemoryKeyValueStore();
      final controller = LocationManagerController(
        storage: LocationStorage(store: mem),
      );

      final first = await controller.addFavorite(
        name: '致理楼L1-307',
        latitude: 22.5307,
        longitude: 113.9348,
      );

      // Same base room name with parenthetical note within ~10m -> deduplicated
      final merged = await controller.upsertFavoriteLocation(
        name: '致理楼L1-307（机房）',
        latitude: 22.53075,
        longitude: 113.93482,
      );
      expect(merged.id, first.id);
      expect(controller.favorites, hasLength(1));

      // Different classroom number at the exact same building coordinates -> NOT merged
      final distinct = await controller.upsertFavoriteLocation(
        name: '致理楼L1-308',
        latitude: 22.53075,
        longitude: 113.93482,
      );
      expect(distinct.id, isNot(first.id));
      expect(controller.favorites, hasLength(2));
    });
  });

  group('Quick auto-rollcall vs first-time confirmation decision', () {
    test('skips picker ONLY when quick mode is on, not forced, and source is known', () async {
      const dummySelection = LocationSelectionResult(
        latitude: 22.5307,
        longitude: 113.9348,
        accuracy: 20,
        name: '致理楼L1-307',
      );
      const fromStore = ResolvedRoomLocation(
        selection: dummySelection,
        source: RoomLocationSource.roomStore,
      );
      const fromFav = ResolvedRoomLocation(
        selection: dummySelection,
        source: RoomLocationSource.favorite,
      );
      const fromOnline = ResolvedRoomLocation(
        selection: dummySelection,
        source: RoomLocationSource.onlineSearch,
      );

      // Known sources skip picker when enabled & not forced
      expect(
        shouldSkipLocationPickerForAutoRollcall(
          quickAutoRollcallEnabled: true,
          forcePicker: false,
          resolved: fromStore,
        ),
        isTrue,
      );
      expect(
        shouldSkipLocationPickerForAutoRollcall(
          quickAutoRollcallEnabled: true,
          forcePicker: false,
          resolved: fromFav,
        ),
        isTrue,
      );

      // First-time online POI search or unresolved ALWAYS opens picker
      expect(
        shouldSkipLocationPickerForAutoRollcall(
          quickAutoRollcallEnabled: true,
          forcePicker: false,
          resolved: fromOnline,
        ),
        isFalse,
      );
      expect(
        shouldSkipLocationPickerForAutoRollcall(
          quickAutoRollcallEnabled: true,
          forcePicker: false,
          resolved: null,
        ),
        isFalse,
      );

      // Toggle off or long-press (forcePicker) ALWAYS opens picker
      expect(
        shouldSkipLocationPickerForAutoRollcall(
          quickAutoRollcallEnabled: false,
          forcePicker: false,
          resolved: fromFav,
        ),
        isFalse,
      );
      expect(
        shouldSkipLocationPickerForAutoRollcall(
          quickAutoRollcallEnabled: true,
          forcePicker: true,
          resolved: fromStore,
        ),
        isFalse,
      );
    });

    test('resolveRoomLocationDetailed reports exact source for store, favorite, and online', () async {
      final mem = InMemoryKeyValueStore();
      final store = RoomLocationStore(store: mem, scope: 'szu');

      final adapter = _StubAdapter((options) async {
        if (options.path == PlaceSearchService.nominatimEndpoint) {
          return ResponseBody.fromString(
            jsonEncode([
              {
                'lat': '22.5307',
                'lon': '113.9348',
                'name': '致理楼L1',
                'display_name': '致理楼L1, 深圳大学',
              },
            ]),
            200,
            headers: const {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        }
        return ResponseBody.fromString(
          jsonEncode({'type': 'FeatureCollection', 'features': const []}),
          200,
          headers: const {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      });
      final service = PlaceSearchService(
        dio: Dio()..httpClientAdapter = adapter,
        store: InMemoryKeyValueStore(),
        nativeGeocoder: (_) async => const <Location>[],
      );

      // 1. Online search -> onlineSearch (isKnown == false)
      final online = await resolveRoomLocationDetailed(
        room: '致理楼L1-307',
        favorites: const [],
        store: store,
        searchService: service,
      );
      expect(online?.source, RoomLocationSource.onlineSearch);
      expect(online?.isKnown, isFalse);

      // 2. Favorite -> favorite (isKnown == true)
      final fav = SavedLocation(
        id: 'fav_1',
        name: '致理楼L1',
        latitude: 22.5307,
        longitude: 113.9348,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      );
      final fromFav = await resolveRoomLocationDetailed(
        room: '致理楼L1-307',
        favorites: [fav],
        store: store,
        searchService: service,
      );
      expect(fromFav?.source, RoomLocationSource.favorite);
      expect(fromFav?.isKnown, isTrue);
      expect(fromFav?.matchedFavorite?.id, 'fav_1');

      // 3. RoomLocationStore -> roomStore (isKnown == true)
      await store.save('致理楼L1-307', online!.selection);
      final fromStore = await resolveRoomLocationDetailed(
        room: '致理楼L1-307',
        favorites: const [],
        store: store,
        searchService: service,
      );
      expect(fromStore?.source, RoomLocationSource.roomStore);
      expect(fromStore?.isKnown, isTrue);

      service.dispose();
    });
  });

  group('Adaptive reminder polling window & notification payload parsing', () {
    test('uses active cadence within ±15m of any lesson and relaxed cadence outside', () {
      final planner = Planner()
        ..put(
          Lesson(
            'morning',
            'tc:1',
            '线性代数',
            '致理楼L1-307',
            '1–2 节',
            DateTime(2026, 12, 23, 8, 30),
            DateTime(2026, 12, 23, 10, 10),
          ),
        );

      // 16 minutes before class -> idle
      expect(
        ReminderPollingPolicy.isInClassWindow(
          planner,
          DateTime(2026, 12, 23, 8, 14),
        ),
        isFalse,
      );
      expect(
        ReminderPollingPolicy.nextInterval(
          planner,
          DateTime(2026, 12, 23, 8, 14),
        ),
        ReminderPollingPolicy.idleInterval,
      );

      // Exactly 15 minutes before class -> active
      expect(
        ReminderPollingPolicy.isInClassWindow(
          planner,
          DateTime(2026, 12, 23, 8, 15),
        ),
        isTrue,
      );
      expect(
        ReminderPollingPolicy.nextInterval(
          planner,
          DateTime(2026, 12, 23, 8, 15),
        ),
        ReminderPollingPolicy.activeClassInterval,
      );

      // Mid-class -> active
      expect(
        ReminderPollingPolicy.nextInterval(
          planner,
          DateTime(2026, 12, 23, 9, 15),
        ),
        ReminderPollingPolicy.activeClassInterval,
      );

      // 15 minutes after class end -> still active
      expect(
        ReminderPollingPolicy.nextInterval(
          planner,
          DateTime(2026, 12, 23, 10, 25),
        ),
        ReminderPollingPolicy.activeClassInterval,
      );

      // 16 minutes after class end -> relaxed idle
      expect(
        ReminderPollingPolicy.nextInterval(
          planner,
          DateTime(2026, 12, 23, 10, 26),
        ),
        ReminderPollingPolicy.idleInterval,
      );

      // Empty planner -> relaxed idle
      expect(
        ReminderPollingPolicy.nextInterval(
          Planner(),
          DateTime(2026, 12, 23, 9, 0),
        ),
        ReminderPollingPolicy.idleInterval,
      );
    });

    test('parseReminderOpenPayload handles bool, int, map, and null cleanly', () {
      expect(
        parseReminderOpenPayload(null),
        (shouldOpen: false, rollcallId: null),
      );
      expect(
        parseReminderOpenPayload(false),
        (shouldOpen: false, rollcallId: null),
      );
      expect(
        parseReminderOpenPayload(true),
        (shouldOpen: true, rollcallId: null),
      );
      expect(
        parseReminderOpenPayload(888),
        (shouldOpen: true, rollcallId: 888),
      );
      expect(
        parseReminderOpenPayload(0),
        (shouldOpen: true, rollcallId: null),
      );
      expect(
        parseReminderOpenPayload({'rollcallId': 456}),
        (shouldOpen: true, rollcallId: 456),
      );
    });

    test('Planner bounds notified/seen tracking sets and formats dayKey/hhmm safely', () {
      final planner = Planner()..alerts = true;
      for (var i = 1; i <= 520; i++) {
        expect(planner.shouldNotify(i, 'pending'), isTrue);
      }
      expect(planner.notified.length, 500);
      expect(planner.notified.contains(1), isFalse);
      expect(planner.notified.contains(520), isTrue);

      final dt = DateTime(2026, 3, 5, 8, 5);
      expect(dayKey(dt), '2026-03-05');
      expect(hhmm(dt), '08:05');
    });
  });
}
