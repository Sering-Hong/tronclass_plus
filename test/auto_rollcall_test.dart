import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart';
import 'package:get/get.dart' hide Response;
import 'package:tronclass/campus/planner.dart';
import 'package:tronclass/data/changke_client.dart';
import 'package:tronclass/data/get_storage.dart';
import 'package:tronclass/data/model/tron_class/rollcalls_response/rollcalls_response.dart';
import 'package:tronclass/path.dart';
import 'package:tronclass/routes.dart';
import 'package:tronclass/tronclass/location/auto_rollcall.dart';
import 'package:tronclass/tronclass/location/auto_rollcall_button.dart';
import 'package:tronclass/tronclass/location/home_location_card.dart';
import 'package:tronclass/tronclass/location/location_manager_controller.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/tronclass/location/location_storage.dart';
import 'package:tronclass/tronclass/location/place_search_service.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';
import 'package:tronclass/tronclass/radar_rollcalls/radar_rollcalls_page.dart';

Rollcalls task({
  int id = 1,
  int courseId = 30,
  String status = 'pending',
  String rollcallStatus = 'in_progress',
  String time = '2026-12-22T10:00:00+08:00',
  bool radar = true,
  bool expired = false,
}) {
  return Rollcalls(
    avatarBigUrl: '',
    className: '',
    courseId: courseId,
    courseTitle: '测试课程',
    createdBy: 1,
    createdByName: '测试老师',
    departmentName: '',
    gradeName: '',
    groupSetId: 0,
    isExpired: expired,
    isNumber: !radar,
    isRadar: radar,
    rollcallId: id,
    rollcallStatus: rollcallStatus,
    rollcallTime: time,
    scored: false,
    source: 'radar',
    status: status,
    studentRollcallId: 0,
    title: '',
    type: 'radar_rollcall',
  );
}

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

Lesson lesson({
  String id = 'lesson',
  String course = 'tc:30',
  String name = '线性代数',
  String room = '致理楼L1-307',
  DateTime? start,
  DateTime? end,
}) {
  final s = start ?? DateTime(2026, 12, 22, 10);
  return Lesson(
    id,
    course,
    name,
    room,
    '3–4 节',
    s,
    end ?? s.add(const Duration(minutes: 100)),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    applicationSupportDirectory = await Directory.systemTemp.createTemp(
      'campus-auto-rollcall-test-',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => applicationSupportDirectory.path,
        );
    await initGetStorage();
  });

  tearDownAll(() async {
    Get.reset();
    await applicationSupportDirectory.delete(recursive: true);
  });

  test('只保留进行中且未完成的雷达点名', () {
    final rows = [
      task(id: 1, time: '2026-12-22T10:00:00+08:00'),
      task(id: 2, time: '2026-12-22T10:05:00+08:00'),
      task(id: 3, expired: true),
      task(id: 4, radar: false),
      task(id: 5, status: 'on_call'),
      task(id: 6, rollcallStatus: 'ended'),
    ];
    final active = activeRadarTasks(rows);
    expect(active.map((e) => e.rollcallId), [2, 1]);
  });

  test('按课程编号匹配当前课表，也可回退到唯一当前课', () {
    final planner = Planner()
      ..put(lesson())
      ..put(
        lesson(
          id: 'other',
          course: 'local:other',
          name: '大学英语',
          room: '汇文楼H3-203',
          start: DateTime(2026, 12, 22, 14),
        ),
      );
    final now = DateTime(2026, 12, 22, 10, 30);
    final linked = matchAutoRollcallTarget(
      tasks: [task(courseId: 30)],
      planner: planner,
      now: now,
    );
    expect(linked!.lesson.id, 'lesson');
    expect(linked.lesson.room, '致理楼L1-307');

    final unlinkedPlanner = Planner()
      ..put(lesson(id: 'manual', course: 'local:manual'));
    final fallback = matchAutoRollcallTarget(
      tasks: [task(courseId: 999)],
      planner: unlinkedPlanner,
      now: now,
    );
    expect(fallback!.lesson.id, 'manual');

    final laterPlanner = Planner()
      ..put(
        lesson(
          id: 'later',
          start: DateTime(2026, 12, 22, 12),
          end: DateTime(2026, 12, 22, 13, 40),
        ),
      );
    final later = matchAutoRollcallTarget(
      tasks: [task(courseId: 30)],
      planner: laterPlanner,
      now: DateTime(2026, 12, 22, 11),
    );
    expect(later!.lesson.id, 'later');

    final endedPlanner = Planner()
      ..put(
        lesson(
          id: 'ended',
          start: DateTime(2026, 12, 22, 8),
          end: DateTime(2026, 12, 22, 9, 40),
        ),
      );
    final ended = matchAutoRollcallTarget(
      tasks: [task(courseId: 30)],
      planner: endedPlanner,
      now: now,
    );
    expect(ended!.lesson.id, 'ended');

    expect(
      matchAutoRollcallTarget(
        tasks: [task(courseId: 30)],
        planner: Planner(),
        now: now,
      ),
      isNull,
    );
  });

  test('教室名会生成楼栋级检索词，同时保留原始教室名', () {
    expect(roomSearchCandidates('致理楼L1-307'), ['致理楼L1', '致理楼L1-307']);
    expect(roomSearchCandidates('汇文楼H3-203'), ['汇文楼H3', '汇文楼H3-203']);
    expect(roomSearchCandidates('致真楼1403'), ['致真楼', '致真楼1403']);
    expect(roomSearchCandidates('元平体育馆4号教室'), ['元平体育馆', '元平体育馆4号教室']);
    expect(roomSearchCandidates('致理楼L2-511（机房）'), ['致理楼L2', '致理楼L2-511（机房）']);
    expect(roomSearchCandidates('A302'), ['A302']);
  });

  test('已确认的教室位置按学校隔离保存', () async {
    final memory = InMemoryKeyValueStore();
    final first = RoomLocationStore(store: memory, scope: 'lms.szu.edu.cn#1');
    final other = RoomLocationStore(store: memory, scope: 'other.edu#2');
    const selection = LocationSelectionResult(
      latitude: 22.5307,
      longitude: 113.9348,
      accuracy: 30,
      crs: CoordinateSystem.wgs84,
      name: '致理楼L1-307',
      address: '深圳大学致理楼L1',
    );
    await first.save('致理楼L1-307', selection);
    expect(first.load('致理楼L1-307')!.latitude, 22.5307);
    expect(other.load('致理楼L1-307'), isNull);
  });

  test('解析教室位置时优先复用确认过的位置和本地收藏', () async {
    final memory = InMemoryKeyValueStore();
    final store = RoomLocationStore(store: memory, scope: 'scope');
    final favorite = SavedLocation(
      id: 'fav_1',
      name: '致理楼L1-307',
      address: '深圳大学致理楼L1-307',
      latitude: 22.5307,
      longitude: 113.9348,
      accuracy: 18,
      crs: CoordinateSystem.wgs84,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );
    final fromFavorite = await resolveRoomLocation(
      room: '致理楼L1-307',
      favorites: [favorite],
      store: store,
    );
    expect(fromFavorite!.latitude, 22.5307);
    expect(fromFavorite.accuracy, 18);
    expect(fromFavorite.name, '致理楼L1-307');

    const cached = LocationSelectionResult(
      latitude: 22.6,
      longitude: 113.9,
      accuracy: 10,
      name: '致理楼L1-307',
    );
    await store.save('致理楼L1-307', cached);
    final fromCache = await resolveRoomLocation(
      room: '致理楼L1-307',
      favorites: const [],
      store: store,
    );
    expect(fromCache!.latitude, 22.6);
  });

  test('在线检索会把教室名简化为楼栋再查找', () async {
    final adapter = _MockHttpClientAdapter((options) async {
      if (options.path == PlaceSearchService.nominatimEndpoint) {
        return _jsonResponse(const <dynamic>[]);
      }
      if (options.path == PlaceSearchService.photonEndpoint) {
        return _jsonResponse({
          'type': 'FeatureCollection',
          'features': [
            {
              'type': 'Feature',
              'geometry': {
                'type': 'Point',
                'coordinates': [113.9348828, 22.5307065],
              },
              'properties': {'name': '致理楼L1', 'city': '深圳市'},
            },
          ],
        });
      }
      return _jsonResponse(const <String, dynamic>{});
    });
    final service = PlaceSearchService(
      dio: Dio()..httpClientAdapter = adapter,
      store: InMemoryKeyValueStore(),
      nativeGeocoder: (_) async => const <Location>[],
    );
    final result = await resolveRoomLocation(
      room: '致理楼L1-307',
      favorites: const [],
      store: RoomLocationStore(store: InMemoryKeyValueStore(), scope: 'scope'),
      nearLat: 22.5359023,
      nearLon: 113.9314749,
      searchService: service,
    );
    expect(result, isNotNull);
    expect(result!.name, '致理楼L1-307');
    expect(result.latitude, closeTo(22.5307065, 1e-6));
    expect(result.longitude, closeTo(113.9348828, 1e-6));
    expect(adapter.recordedRequests.first.queryParameters['q'], '致理楼L1');
    service.dispose();
  });

  testWidgets('自动点名按钮在关闭一键直达时先地图确认，并同步收藏与当前定位后提交签到', (tester) async {
    Get.reset();
    final locationController = Get.put(
      LocationManagerController(
        storage: LocationStorage(store: InMemoryKeyValueStore()),
      ),
      permanent: true,
    );
    await locationController.setQuickAutoRollcall(false);
    await locationController.addFavorite(
      name: '致理楼L1-307',
      address: '深圳大学致理楼L1-307',
      latitude: 22.5307,
      longitude: 113.9348,
      accuracy: 20,
    );
    final client = ChangkeClient.getInstance(username: 'auto-flow-test');
    client.adoptSession('auto-flow-session');
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day);
    final end = DateTime(now.year, now.month, now.day, 23, 59, 59);
    final planner = Planner()
      ..put(
        Lesson('lesson', 'tc:30', '线性代数', '致理楼L1-307', '3–4 节', start, end),
      );
    final key = accountKey(client.orgKey, client.username);
    await getStorage.write(key, planner.encode());

    final puts = <RequestOptions>[];
    client.dio.interceptors.clear();
    client.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'GET' &&
              options.path.contains('/api/radar/rollcalls')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'rollcalls': [
                    {
                      'rollcall_id': 456,
                      'course_id': 30,
                      'course_title': '线性代数',
                      'created_by_name': '测试老师',
                      'rollcall_time': now.toIso8601String(),
                      'status': 'pending',
                      'is_radar': true,
                      'rollcall_status': 'in_progress',
                      'is_expired': false,
                    },
                  ],
                },
              ),
            );
            return;
          }
          if (options.method == 'PUT' && options.path.contains('/answer')) {
            puts.add(options);
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {'status': 'on_call'},
              ),
            );
            return;
          }
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: <String, dynamic>{},
            ),
          );
        },
      ),
    );

    await tester.pumpWidget(
      GetMaterialApp(
        initialRoute: '/',
        getPages: [
          GetPage(
            name: '/',
            page: () => Scaffold(
              body: Center(
                child: AutoRollcallButton(controller: locationController),
              ),
            ),
          ),
          GetPage(
            name: AppRoute.mapLocationPickerPage,
            page: () {
              final args = Get.arguments as LocationPickerPageArgs;
              return Scaffold(
                body: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(args.title ?? ''),
                      Text(args.initialName ?? ''),
                      FilledButton(
                        onPressed: () => Get.back(
                          result: const LocationSelectionResult(
                            latitude: 22.5307,
                            longitude: 113.9348,
                            accuracy: 20,
                            name: '致理楼L1-307',
                            address: '深圳大学致理楼L1-307',
                          ),
                        ),
                        child: Text(args.confirmLabel ?? '确认'),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          GetPage(
            name: AppRoute.radarRollcallsPage,
            page: () => RadarRollcallsPage(
              args: Get.arguments as RadarRollcallsPageArgs,
            ),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('自动点名'));
    await tester.pumpAndSettle();
    expect(find.text('自动点名 · 线性代数'), findsOneWidget);
    expect(find.text('致理楼L1-307'), findsOneWidget);
    expect(find.text('确认并点名'), findsOneWidget);

    await tester.tap(find.text('确认并点名'));
    await tester.pumpAndSettle();
    expect(puts, hasLength(1));
    expect(puts.single.path, contains('/api/rollcall/456/answer'));
    expect(find.text('签到成功'), findsOneWidget);
    expect(locationController.mode, LocationMode.preset);
    expect(locationController.activeLocation?.name, '致理楼L1-307');
    expect(locationController.favorites, hasLength(1));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await getStorage.remove(key);
    Get.reset();
  });

  testWidgets('已收藏教室开启一键直达时跳过地图确认直接切换定位并签到，长按仍打开地图', (tester) async {
    Get.reset();
    final locationController = Get.put(
      LocationManagerController(
        storage: LocationStorage(store: InMemoryKeyValueStore()),
      ),
      permanent: true,
    );
    expect(locationController.quickAutoRollcall, isTrue);
    await locationController.addFavorite(
      name: '致理楼L1-307',
      address: '深圳大学致理楼L1-307',
      latitude: 22.5307,
      longitude: 113.9348,
      accuracy: 20,
    );
    final client = ChangkeClient.getInstance(username: 'auto-quick-test');
    client.adoptSession('auto-quick-session');
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day);
    final end = DateTime(now.year, now.month, now.day, 23, 59, 59);
    final planner = Planner()
      ..put(
        Lesson('lesson', 'tc:30', '线性代数', '致理楼L1-307', '3–4 节', start, end),
      );
    final key = accountKey(client.orgKey, client.username);
    await getStorage.write(key, planner.encode());

    final puts = <RequestOptions>[];
    var pickerOpened = 0;
    client.dio.interceptors.clear();
    client.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'GET' &&
              options.path.contains('/api/radar/rollcalls')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'rollcalls': [
                    {
                      'rollcall_id': 789,
                      'course_id': 30,
                      'course_title': '线性代数',
                      'created_by_name': '测试老师',
                      'rollcall_time': now.toIso8601String(),
                      'status': 'pending',
                      'is_radar': true,
                      'rollcall_status': 'in_progress',
                      'is_expired': false,
                    },
                  ],
                },
              ),
            );
            return;
          }
          if (options.method == 'PUT' && options.path.contains('/answer')) {
            puts.add(options);
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {'status': 'on_call'},
              ),
            );
            return;
          }
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: <String, dynamic>{},
            ),
          );
        },
      ),
    );

    await tester.pumpWidget(
      GetMaterialApp(
        initialRoute: '/',
        getPages: [
          GetPage(
            name: '/',
            page: () => Scaffold(
              body: Center(
                child: AutoRollcallButton(controller: locationController),
              ),
            ),
          ),
          GetPage(
            name: AppRoute.mapLocationPickerPage,
            page: () {
              pickerOpened++;
              final args = Get.arguments as LocationPickerPageArgs;
              return Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Get.back(),
                    child: Text(args.title ?? '地图选点'),
                  ),
                ),
              );
            },
          ),
          GetPage(
            name: AppRoute.radarRollcallsPage,
            page: () => RadarRollcallsPage(
              args: Get.arguments as RadarRollcallsPageArgs,
            ),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    // 单击：已知收藏教室跳过地图确认，直接切换当前定位并签到
    await tester.tap(find.text('自动点名'));
    await tester.pumpAndSettle();
    expect(pickerOpened, 0);
    expect(puts, hasLength(1));
    expect(puts.single.path, contains('/api/rollcall/789/answer'));
    expect(locationController.mode, LocationMode.preset);
    expect(locationController.activeLocation?.name, '致理楼L1-307');
    expect(find.text('签到成功'), findsOneWidget);

    // 返回首页并长按：强制打开地图选点页
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('自动点名'));
    await tester.pumpAndSettle();
    expect(pickerOpened, 1);
    expect(find.text('自动点名 · 线性代数'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await getStorage.remove(key);
    Get.reset();
  });

  testWidgets('签到定位卡片的自动点名位于地图选点右侧', (tester) async {
    Get.reset();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Get.put(
      LocationManagerController(
        storage: LocationStorage(store: InMemoryKeyValueStore()),
      ),
      permanent: true,
    );
    await tester.pumpWidget(
      GetMaterialApp(
        home: const Scaffold(
          body: SingleChildScrollView(child: HomeLocationCard()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('自动点名'), findsOneWidget);
    final mapX = tester.getTopLeft(find.text('地图选点')).dx;
    final autoX = tester.getTopLeft(find.text('自动点名')).dx;
    expect(autoX, greaterThan(mapX));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    Get.reset();
  });

  testWidgets('带确认位置的雷达点名页会自动提交签到', (tester) async {
    final client = ChangkeClient.getInstance(username: 'auto-rollcall-test');
    client.adoptSession('auto-test-session');
    final requests = <RequestOptions>[];
    client.dio.interceptors.clear();
    client.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {'status': 'on_call'},
            ),
          );
        },
      ),
    );

    await tester.pumpWidget(
      GetMaterialApp(
        home: RadarRollcallsPage(
          args: RadarRollcallsPageArgs(
            rollcallId: 456,
            initialSelection: const LocationSelectionResult(
              latitude: 22.5307,
              longitude: 113.9348,
              accuracy: 20,
              crs: CoordinateSystem.wgs84,
              name: '致理楼L1-307',
            ),
            locationLabel: '致理楼L1-307',
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(requests, hasLength(1));
    expect(requests.single.method, 'PUT');
    expect(requests.single.path, contains('/api/rollcall/456/answer'));
    expect(find.text('签到成功'), findsOneWidget);
    expect(find.text('定位：致理楼L1-307'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
