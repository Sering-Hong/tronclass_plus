import 'package:tronclass/data/changke_client.dart';
import 'package:tronclass/campus/planner.dart';
import 'package:dio/dio.dart' as dio;
import 'dart:io';
import 'package:flutter/services.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:tronclass/data/get_storage.dart';
import 'package:tronclass/campus/shell.dart';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:tronclass/path.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    applicationSupportDirectory = await Directory.systemTemp.createTemp(
      'campus-test-',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => applicationSupportDirectory.path,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('campus/reminders'),
          (call) async => false,
        );
    await initGetStorage();
  });
  tearDownAll(() async {
    Get.reset();
    await applicationSupportDirectory.delete(recursive: true);
  });
  testWidgets('课程助手界面快照', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final key = GlobalKey();
    await t.runAsync(() async {
      final loader = FontLoader('Preview');
      loader.addFont(
        File(
          '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
        ).readAsBytes().then((v) => ByteData.sublistView(v)),
      );
      await loader.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    });
    final c = ChangkeClient.getInstance(username: 'demo');
    c.adoptSession('fixture');
    final now = DateTime.now(), p = Planner();
    final monday = DateTime(now.year, now.month, now.day - now.weekday + 1);
    final courses = ['高等数学', '大学英语', '程序设计', '体育', '线性代数', '大学物理'];
    final rooms = ['A302', 'B205', '机房3', '东操场', 'C302', 'A106'];
    for (final (d, h, i) in [
      (0, 8, 0),
      (0, 14, 4),
      (1, 8, 1),
      (1, 14, 3),
      (1, 19, 2),
      (2, 10, 0),
      (2, 16, 5),
      (3, 8, 5),
      (3, 14, 2),
      (4, 10, 1),
      (4, 16, 4),
    ]) {
      final s = monday.add(Duration(days: d, hours: h));
      p.put(
        Lesson(
          '$d-$h',
          'tc:${i + 1}',
          courses[i],
          rooms[i],
          {8: '1–2 节', 10: '3–4 节', 14: '5–6 节', 16: '7–8 节', 19: '9–10 节'}[h]!,
          s,
          s.add(const Duration(minutes: 100)),
        ),
      );
    }
    p.homework.addAll([
      Homework('tc:1', '第 5 章课后练习', now),
      Homework('tc:2', '完成 Unit 6 听力练习', now.add(const Duration(days: 1))),
    ]);
    getStorage.write(accountKey(c.orgKey, c.username), p.encode());
    var number = false;
    c.dio.interceptors.clear();
    c.dio.interceptors.add(
      dio.InterceptorsWrapper(
        onRequest: (o, h) => h.resolve(
          dio.Response(
            requestOptions: o,
            statusCode: 200,
            data: {
              'rollcalls': [
                {
                  'rollcall_id': number ? 82 : 81,
                  'course_id': 2,
                  'course_title': '大学英语',
                  'created_by_name': '陈老师',
                  'rollcall_time': monday
                      .add(const Duration(days: 1, hours: 8, minutes: 2))
                      .toIso8601String(),
                  'status': 'pending',
                  'is_radar': !number,
                  'is_number': number,
                  'rollcall_status': 'in_progress',
                },
              ],
            },
          ),
        ),
      ),
    );
    await t.pumpWidget(
      RepaintBoundary(
        key: key,
        child: GetMaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            fontFamily: 'Preview',
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xff405dc9),
            ),
          ),
          debugShowCheckedModeBanner: false,
          home: const CampusShell(),
        ),
      ),
    );
    Future<void> save(String name) async {
      await t.pumpAndSettle();
      await t.runAsync(() async {
        final obj =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await obj.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
          'docs/screens/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    await save('home');
    await t.tap(find.text('课表').last);
    await save('week');
    await t.tap(find.text('签到').last);
    await save('active');
    number = true;
    await t.tap(find.text('刷新任务'));
    await t.pumpAndSettle();
    await t.tap(find.text('输入数字签到'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '0123');
    await save('number');
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('点名记录').first);
    await save('history');
    await t.tap(find.text('再记一次点名'));
    await save('record');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
  });
}
