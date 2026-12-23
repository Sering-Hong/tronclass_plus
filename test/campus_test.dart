import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tronclass/campus/editor.dart';
import 'package:tronclass/campus/planner.dart';

void main() {
  final l = Lesson(
    'id',
    'tc:1',
    '数学',
    'A302',
    '1–2 节',
    DateTime(2026, 12, 22, 8),
    DateTime(2026, 12, 22, 9, 40),
  );
  Future<Planner> launch(WidgetTester t, int tab) async {
    final p = Planner()..put(l);
    t.view.physicalSize = const Size(320, 650);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(home: CourseEditor(p, l, tab: tab)));
    await t.pumpAndSettle();
    return p;
  }

  Future<void> tap(WidgetTester t, String text) async {
    final f = find.text(text).last;
    await t.ensureVisible(f);
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets('一次点名必须选齐方式和时段，多次仍只计一堂课', (t) async {
    final p = await launch(t, 2);
    await tap(t, '记录点名');
    await tap(t, '口头点名');
    expect(
      t.widget<FilledButton>(find.widgetWithText(FilledButton, '确定')).onPressed,
      isNull,
    );
    await tap(t, '课前');
    await tap(t, '确定');
    await tap(t, '再记一次点名');
    await tap(t, '数字点名');
    await tap(t, '下课前');
    await tap(t, '确定');
    expect(p.calls['id']!.length, 2);
    expect(p.stats('tc:1'), (called: 1, total: 1));
  });
  testWidgets('未点名和撤销', (t) async {
    final p = await launch(t, 2);
    await tap(t, '本堂课未点名');
    expect(p.stats('tc:1'), (called: 0, total: 1));
    await tap(t, '已记为未点名 · 撤销');
    expect(p.stats('tc:1').total, 0);
  });
  testWidgets('作业可新增、完成和删除', (t) async {
    final p = await launch(t, 1);
    await tap(t, '＋ 记作业');
    await t.enterText(find.byType(TextFormField), '习题 1');
    await t.pumpAndSettle();
    await tap(t, '确定');
    expect(p.homework.single.text, '习题 1');
    await t.tap(find.byType(Checkbox));
    await t.pumpAndSettle();
    expect(p.homework.single.done, true);
    await t.tap(find.byTooltip('删除'));
    await t.pumpAndSettle();
    expect(p.homework, isEmpty);
  });
  testWidgets('空名称不能保存', (t) async {
    await launch(t, 0);
    await t.enterText(find.byType(TextField).first, ' ');
    await tap(t, '保存修改');
    expect(find.text('请检查课程、日期和起止时间'), findsOneWidget);
  });
}
