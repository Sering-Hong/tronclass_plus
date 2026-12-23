import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tronclass/campus/planner.dart';
import 'package:tronclass/tronclass/location/auto_rollcall.dart';
import 'package:tronclass/tronclass/location/campus_bundle_export.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/tronclass/location/location_storage.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';
import 'package:tronclass/utils/coord_transform.dart';

void main() {
  group('campus_bundle_v1 export', () {
    test(
      'folds multi-week occurrences with sorted weeks and accurate Monday firstWeekDate across month/DST dates',
      () {
        final planner = Planner();
        // Earliest lesson is Wednesday 2026-03-04 -> Monday is 2026-03-02 00:00:00 local.
        // Subsequent occurrences span US/EU DST transition weeks (Mar 11, Mar 25, Apr 01).
        planner.put(
          Lesson(
            'math-w4',
            'tc:10086',
            '高等数学',
            '致理楼 L1-307',
            '1–2 节',
            DateTime(2026, 3, 25, 8, 30),
            DateTime(2026, 3, 25, 10, 5),
          ),
        );
        planner.put(
          Lesson(
            'math-w1',
            'tc:10086',
            '高等数学',
            '致理楼L1-307',
            '1–2 节',
            DateTime(2026, 3, 4, 8, 30),
            DateTime(2026, 3, 4, 10, 5),
          ),
        );
        planner.put(
          Lesson(
            'math-w2',
            'tc:10086',
            '高等数学',
            '致理楼L1-307',
            '1–2 节',
            DateTime(2026, 3, 11, 8, 30),
            DateTime(2026, 3, 11, 10, 5),
          ),
        );
        planner.put(
          Lesson(
            'math-w5',
            'tc:10086',
            '高等数学',
            '致理楼L1-307',
            '1–2 节',
            DateTime(2026, 4, 1, 8, 30),
            DateTime(2026, 4, 1, 10, 5),
          ),
        );
        // Sunday lesson in week 1 (2026-03-08) should still be week 1, dayOfWeek 7.
        planner.put(
          Lesson(
            'pe-w1',
            'local-pe',
            '体育',
            '田径场',
            '5–6 节',
            DateTime(2026, 3, 8, 14, 0),
            DateTime(2026, 3, 8, 15, 40),
          ),
        );

        final exportedAt = DateTime.utc(2026, 12, 23, 9, 30);
        final bundle = buildCampusBundleExport(
          planner,
          const <SavedLocation>[],
          exportedAt: exportedAt,
        );

        expect(bundle.summary.rawOccurrenceCount, 5);
        expect(bundle.summary.foldedLessonCount, 2);
        expect(bundle.summary.locationCount, 0);

        final expectedMonday = DateTime(2026, 3, 2);
        expect(bundle.firstWeekDate, expectedMonday.millisecondsSinceEpoch);

        final decoded = jsonDecode(bundle.json) as Map<String, dynamic>;
        expect(decoded['format'], 'campus_bundle_v1');
        expect(decoded['source'], 'tronclass');
        expect(decoded['exportedAt'], '2026-12-23T09:30:00.000Z');
        expect(decoded['firstWeekDate'], expectedMonday.millisecondsSinceEpoch);

        final lessons = (decoded['lessons'] as List)
            .cast<Map<String, dynamic>>();
        expect(lessons, hasLength(2));

        // Sorted by dayOfWeek: Wednesday (3) before Sunday (7).
        final math = lessons[0];
        expect(math['courseId'], 10086);
        expect(math['classId'], 0);
        expect(math['courseName'], '高等数学');
        expect(math['teacherName'], '');
        expect(math['dayOfWeek'], DateTime.wednesday);
        expect(math['startMinuteOfDay'], 8 * 60 + 30);
        expect(math['endMinuteOfDay'], 10 * 60 + 5);
        expect(math['startTime'], '08:30');
        expect(math['endTime'], '10:05');
        expect(math['weeks'], '1,2,4,5');

        final pe = lessons[1];
        expect(pe['courseId'], 0);
        expect(pe['courseName'], '体育');
        expect(pe['location'], '田径场');
        expect(pe['dayOfWeek'], DateTime.sunday);
        expect(pe['weeks'], '1');
      },
    );

    test(
      'distinguishes different rooms or time slots for the same course',
      () {
        final planner = Planner()
          ..put(
            Lesson(
              'cs-mon-a',
              'tc:2048',
              '操作系统',
              '致理楼L1-307',
              '1–2 节',
              DateTime(2026, 9, 7, 8, 30),
              DateTime(2026, 9, 7, 10, 5),
            ),
          )
          ..put(
            Lesson(
              'cs-mon-b',
              'tc:2048',
              '操作系统',
              '致理楼L1-308',
              '1–2 节',
              DateTime(2026, 9, 14, 8, 30),
              DateTime(2026, 9, 14, 10, 5),
            ),
          )
          ..put(
            Lesson(
              'cs-mon-pm',
              'tc:2048',
              '操作系统',
              '致理楼L1-307',
              '5–6 节',
              DateTime(2026, 9, 7, 14, 0),
              DateTime(2026, 9, 7, 15, 35),
            ),
          );

        final rawJson = exportCampusBundleJson(
          planner,
          const <SavedLocation>[],
          exportedAt: DateTime.utc(2026, 9, 1),
        );
        final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
        final lessons = (decoded['lessons'] as List)
            .cast<Map<String, dynamic>>();

        expect(lessons, hasLength(3));
        expect(lessons[0]['location'], '致理楼L1-307');
        expect(lessons[0]['startTime'], '08:30');
        expect(lessons[0]['weeks'], '1');

        expect(lessons[1]['location'], '致理楼L1-308');
        expect(lessons[1]['startTime'], '08:30');
        expect(lessons[1]['weeks'], '2');

        expect(lessons[2]['location'], '致理楼L1-307');
        expect(lessons[2]['startTime'], '14:00');
        expect(lessons[2]['weeks'], '1');
      },
    );

    test(
      'combines favorites and RoomLocationStore without duplicating normalized names and converts to wgs84',
      () async {
        const wgsLatA = 22.5359023;
        const wgsLonA = 113.9314749;
        const wgsLatB = 22.5312000;
        const wgsLonB = 113.9368000;
        final gcjA = CoordTransform.wgs84ToGcj02(wgsLatA, wgsLonA);
        final gcjB = CoordTransform.wgs84ToGcj02(wgsLatB, wgsLonB);

        final now = DateTime.utc(2026, 12, 23);
        final favorites = <SavedLocation>[
          SavedLocation(
            id: 'fav-1',
            name: '致理楼L1-307',
            address: '深圳大学粤海校区',
            latitude: gcjA[0],
            longitude: gcjA[1],
            crs: CoordinateSystem.gcj02,
            createdAt: now,
            updatedAt: now,
          ),
        ];

        final mem = InMemoryKeyValueStore();
        final roomStore = RoomLocationStore(store: mem, scope: 'szu');
        // Normalized duplicate of favorite should be skipped.
        await roomStore.save(
          '致理楼 L1-307',
          const LocationSelectionResult(
            latitude: 22.5000,
            longitude: 113.9000,
            accuracy: 20,
            crs: CoordinateSystem.wgs84,
            name: '致理楼 L1-307',
            address: '重复记忆',
          ),
        );
        // Extra room only in RoomLocationStore (GCJ-02) should be appended and converted to WGS-84.
        await roomStore.save(
          '汇文楼H3-203',
          LocationSelectionResult(
            latitude: gcjB[0],
            longitude: gcjB[1],
            accuracy: 25,
            crs: CoordinateSystem.gcj02,
            name: '汇文楼H3-203',
            address: '粤海校区汇文楼',
          ),
        );

        final bundle = buildCampusBundleExport(
          Planner(),
          favorites,
          rememberedRooms: roomStore.loadAll(),
          exportedAt: now,
        );

        expect(bundle.summary.locationCount, 2);
        final decoded = jsonDecode(bundle.json) as Map<String, dynamic>;
        final locations = (decoded['locations'] as List)
            .cast<Map<String, dynamic>>();
        expect(locations, hasLength(2));

        expect(locations[0]['name'], '致理楼L1-307');
        expect(locations[0]['address'], '深圳大学粤海校区');
        expect(locations[0]['crs'], 'wgs84');
        expect(
          CoordTransform.distanceMeters(
            (locations[0]['latitude'] as num).toDouble(),
            (locations[0]['longitude'] as num).toDouble(),
            wgsLatA,
            wgsLonA,
          ),
          lessThan(2.0),
        );

        expect(locations[1]['name'], '汇文楼H3-203');
        expect(locations[1]['address'], '粤海校区汇文楼');
        expect(locations[1]['crs'], 'wgs84');
        expect(
          CoordTransform.distanceMeters(
            (locations[1]['latitude'] as num).toDouble(),
            (locations[1]['longitude'] as num).toDouble(),
            wgsLatB,
            wgsLonB,
          ),
          lessThan(2.0),
        );

        // When includeLocations is false, locations list is empty.
        final withoutLocations = buildCampusBundleExport(
          Planner(),
          favorites,
          rememberedRooms: roomStore.loadAll(),
          includeLocations: false,
          exportedAt: now,
        );
        expect(withoutLocations.summary.locationCount, 0);
        final decodedWithout =
            jsonDecode(withoutLocations.json) as Map<String, dynamic>;
        expect(decodedWithout['locations'], isEmpty);
      },
    );

    test('handles empty planner cleanly', () {
      final bundle = buildCampusBundleExport(
        Planner(),
        const <SavedLocation>[],
        exportedAt: DateTime.utc(2026, 12, 23),
      );
      expect(bundle.firstWeekDate, 0);
      expect(bundle.summary.foldedLessonCount, 0);
      expect(bundle.summary.rawOccurrenceCount, 0);
      expect(bundle.summary.locationCount, 0);

      final decoded = jsonDecode(bundle.json) as Map<String, dynamic>;
      expect(decoded['format'], 'campus_bundle_v1');
      expect(decoded['source'], 'tronclass');
      expect(decoded['firstWeekDate'], 0);
      expect(decoded['lessons'], isEmpty);
      expect(decoded['locations'], isEmpty);
    });
  });
}
