import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:tronclass/campus/check_in.dart';

void main() {
  test('四位数字保留前导零，拒绝缺位及混合字符', () {
    expect(validCode('0012'), isTrue);
    for (final bad in ['', '12', '00000', '+123', 'abcd', '1 23']) {
      expect(validCode(bad), isFalse);
    }
  });
  test('二维码与任务一致或从通用入口进入', () {
    expect(validScan('7', 'payload', 7), isTrue);
    expect(validScan('7', 'payload', null), isTrue);
    expect(validScan('7', 'payload', 8), isFalse);
    expect(validScan('7', '', 7), isFalse);
    expect(validScan('-1', 'x', null), isFalse);
    expect(validScan(null, 'x', null), isFalse);
    expect(validScan('7', 7, 7), isFalse);
  });
  test('只接受新取得且未标记模拟的设备定位，允许轻微时钟偏移并拒绝无效坐标', () {
    final now = DateTime(2026, 12, 22);
    Position fix({
      int age = 0,
      bool mock = false,
      double accuracy = 5,
      double latitude = 2,
      double longitude = 1,
    }) => Position(
      longitude: longitude,
      latitude: latitude,
      timestamp: now.subtract(Duration(seconds: age)),
      accuracy: accuracy,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
      isMocked: mock,
    );
    expect(usableFix(fix(), now), isTrue);
    expect(usableFix(fix(age: -1), now), isTrue);
    expect(usableFix(fix(age: -5), now), isTrue);
    expect(usableFix(fix(age: -6), now), isFalse);
    expect(usableFix(fix(age: 21), now), isFalse);
    expect(usableFix(fix(mock: true), now), isFalse);
    expect(usableFix(fix(accuracy: 0), now), isFalse);
    expect(usableFix(fix(latitude: 0, longitude: 0), now), isFalse);
    expect(usableFix(fix(latitude: double.nan), now), isFalse);
    expect(usableFix(fix(longitude: 181), now), isFalse);
  });
  testWidgets('输入不完整时禁用提交，等待结果时阻止重复点击', (t) async {
    final pending = Completer<bool>();
    final got = <String>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NumberEntry(
            course: '数学',
            send: (s) {
              got.add(s);
              return pending.future;
            },
          ),
        ),
      ),
    );
    await t.enterText(find.byType(TextField), '01');
    await t.pump();
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await t.enterText(find.byType(TextField), '0123');
    await t.pump();
    await t.tap(find.text('提交签到'));
    await t.pump();
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    expect(got, ['0123']);
    pending.complete(false);
    await t.pumpAndSettle();
    expect(find.textContaining('未签到成功'), findsOneWidget);
  });
}
