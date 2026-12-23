import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:tronclass/campus/planner.dart';
import 'package:tronclass/campus/reminder_card.dart';
import 'package:tronclass/data/changke_client.dart';
import 'package:tronclass/data/get_storage.dart';
import 'package:tronclass/data/model/tron_class/rollcalls_response/rollcalls_response.dart';
import 'package:tronclass/main.dart';
import 'package:tronclass/path.dart';

Rollcalls task({String? rollcallTime}) {
  return Rollcalls(
    avatarBigUrl: '',
    className: '',
    courseId: 30,
    courseTitle: '线性代数',
    createdBy: 1,
    createdByName: '测试老师',
    departmentName: '',
    gradeName: '',
    groupSetId: 0,
    isExpired: false,
    isNumber: false,
    isRadar: true,
    rollcallId: 888,
    rollcallStatus: 'in_progress',
    rollcallTime: rollcallTime ?? '2026-12-22T14:05:00',
    scored: false,
    source: 'radar',
    status: 'pending',
    studentRollcallId: 0,
    title: '',
    type: 'radar_rollcall',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    applicationSupportDirectory = await Directory.systemTemp.createTemp(
      'campus-reminder-test-',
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

  test('提醒任务卡使用固定模板', () {
    final card = RollcallReminderCard.fromTask(
      task(rollcallTime: '2026-12-22T14:05:00'),
      method: '雷达点名',
    );
    expect(card.title, '签到提醒 · 线性代数');
    expect(card.body, '雷达点名 · 测试老师');
    expect(card.actionLabel, '查看签到');
    expect(card.card, contains('课程：线性代数'));
    expect(card.card, contains('点名方式：雷达点名'));
    expect(card.card, contains('发起老师：测试老师'));
    expect(card.card, contains('发起时间：14:05'));
    expect(card.toChannelArgs(), {
      'id': 888,
      'title': '签到提醒 · 线性代数',
      'body': '雷达点名 · 测试老师',
      'card': card.card,
      'action': '查看签到',
    });
  });

  testWidgets('开启提醒后检测到任务会向系统通知发送任务卡', (tester) async {
    Get.reset();
    final client = ChangkeClient.getInstance(username: 'reminder-test');
    client.adoptSession('reminder-session');
    final now = DateTime.now();
    final planner = Planner()
      ..put(
        Lesson(
          'lesson',
          'tc:30',
          '线性代数',
          '致理楼L1-307',
          '3–4 节',
          DateTime(now.year, now.month, now.day),
          DateTime(now.year, now.month, now.day, 23, 59, 59),
        ),
      )
      ..alerts = true;
    final key = accountKey(client.orgKey, client.username);
    await getStorage.write(key, planner.encode());

    final posts = <Map<String, dynamic>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('campus/reminders'), (
          call,
        ) async {
          if (call.method == 'post') {
            final args = call.arguments;
            if (args is Map) {
              posts.add(Map<String, dynamic>.from(args));
            }
            return true;
          }
          if (call.method == 'initial') return false;
          return null;
        });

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
                      'rollcall_id': 888,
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

    await tester.pumpWidget(const TronClassPlusApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('签到').last);
    await tester.pumpAndSettle();

    expect(posts, hasLength(1));
    expect(posts.single['id'], 888);
    expect(posts.single['title'], '签到提醒 · 线性代数');
    expect(posts.single['body'], '雷达点名 · 测试老师');
    expect(posts.single['card'], contains('点名方式：雷达点名'));
    expect(posts.single['card'], contains('发起老师：测试老师'));
    expect(posts.single['action'], '查看签到');

    await tester.tap(find.text('刷新任务'));
    await tester.pumpAndSettle();
    expect(posts, hasLength(1));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await getStorage.remove(key);
    Get.reset();
  });
}
