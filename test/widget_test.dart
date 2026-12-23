import 'dart:async';
import 'package:geolocator/geolocator.dart';
import 'package:tronclass/campus/check_in.dart';
import 'package:tronclass/data/changke_client.dart';
import 'package:tronclass/auth/auth_controller.dart';
import 'package:tronclass/campus/planner.dart';
import 'package:dio/dio.dart' as dio;
import 'dart:io';
import 'package:flutter/services.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:tronclass/data/get_storage.dart';
import 'package:tronclass/main.dart';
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
    await initGetStorage();
  });
  tearDownAll(() async {
    Get.reset();
    await applicationSupportDirectory.delete(recursive: true);
  });
  testWidgets('App renders root page and protects personal data before login', (
    tester,
  ) async {
    await tester.pumpWidget(const TronClassPlusApp());
    await tester.pumpAndSettle();
    expect(find.byType(TronClassPlusApp), findsOneWidget);
    expect(find.text('登录校园账号'), findsOneWidget);
    await tester.tap(find.text('课表'));
    await tester.pumpAndSettle();
    expect(find.text('登录校园账号'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
  testWidgets('关联课程只记录一次，切换账号不显示上个账号的课程', (tester) async {
    Get.reset();
    final c = ChangkeClient.getInstance(username: 'local-student-a');
    c.adoptSession('test-only');
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day, 8);
    final key = accountKey(c.orgKey, c.username);
    final p = Planner()
      ..put(
        Lesson(
          'one',
          'tc:30',
          '测试课',
          '教室A',
          '1–2 节',
          start,
          start.add(const Duration(minutes: 100)),
        ),
      );
    getStorage.write(key, p.encode());
    final answers = <String>[];
    c.dio.interceptors.clear();
    c.dio.interceptors.add(
      dio.InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'PUT') {
            answers.add(options.data['numberCode'] as String);
            handler.resolve(
              dio.Response(
                requestOptions: options,
                statusCode: 200,
                data: {'status': 'on_call'},
              ),
            );
            return;
          }
          handler.resolve(
            dio.Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'rollcalls': [
                  {
                    'rollcall_id': 95,
                    'course_id': 30,
                    'course_title': '测试课',
                    'created_by_name': '测试老师',
                    'rollcall_time': start.toIso8601String(),
                    'status': answers.isEmpty ? 'pending' : 'on_call_fine',
                    'is_number': true,
                    'rollcall_status': 'in_progress',
                  },
                ],
              },
            ),
          );
        },
      ),
    );
    await tester.pumpWidget(const TronClassPlusApp());
    await tester.pumpAndSettle();
    expect(find.text('测试课'), findsOneWidget);
    await tester.tap(find.text('课表'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('显示周末'));
    await tester.pumpAndSettle();
    expect(find.text('测试课'), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('签到').last);
      await tester.pumpAndSettle();
      expect(find.text('待签到'), findsOneWidget);
      expect(find.textContaining('测试老师'), findsOneWidget);
    }
    expect(find.text('扫码签到'), findsOneWidget);
    await tester.tap(find.text('输入数字签到'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '0012');
    await tester.pump();
    await tester.tap(find.text('提交签到'));
    await tester.pumpAndSettle();
    expect(answers, ['0012']);
    expect(find.text('已签到'), findsOneWidget);
    expect(find.text('输入数字签到'), findsNothing);
    expect(Planner.read(getStorage.read<String>(key)).calls['one']!.length, 1);
    ChangkeClient.getInstance(
      username: 'local-student-b',
    ).adoptSession('test-only-b');
    Get.find<AuthController>().refreshState();
    await tester.pumpAndSettle();
    expect(find.text('测试课'), findsNothing);
    expect(find.textContaining('测试老师'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('取消定位后异步结果不会提交，也不会覆盖取消提示', (t) async {
    final wait = Completer<Position>();
    final client = ChangkeClient.getInstance(username: 'local-test');
    client.adoptSession('local-only');
    var requests = 0;
    client.dio.interceptors.clear();
    client.dio.interceptors.add(
      dio.InterceptorsWrapper(
        onRequest: (options, handler) {
          requests++;
          handler.resolve(
            dio.Response(
              requestOptions: options,
              statusCode: 400,
              data: <String, dynamic>{},
            ),
          );
        },
      ),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RadarSwitch(
            task: 12,
            room: 'A302',
            available: () => true,
            refresh: () {},
            locate: () => wait.future,
          ),
        ),
      ),
    );
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    wait.completeError(TimeoutException('late'));
    await t.pumpAndSettle();
    expect(find.textContaining('已取消'), findsOneWidget);
    expect(requests, 0);
  });
}
