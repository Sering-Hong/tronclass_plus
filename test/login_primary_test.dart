import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:tronclass/auth/login_page.dart';
import 'package:tronclass/auth/org_search_page.dart';
import 'package:tronclass/auth/web_login_credential.dart';
import 'package:tronclass/data/get_storage.dart';
import 'package:tronclass/data/org_store.dart';
import 'package:tronclass/path.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    applicationSupportDirectory = await Directory.systemTemp.createTemp(
      'campus-login-test-',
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

  test('首次启动默认学校为深圳大学，配置使用国内 cn 节点', () {
    expect(AppOrg.current, AppOrg.szu);
    expect(AppOrg.szu.area, 'cn');
    expect(AppOrg.szu.orgName, '深圳大学');
    expect(AppOrg.szu.apiUrl, 'https://lms.szu.edu.cn');
    expect(AppOrg.szu.identityConfig!.realm, 'szu');
    expect(AppOrg.szu.identityConfig!.resource, 'TronClassApp');
    expect(AppOrg.szu.supportsIdentityLogin, isTrue);
  });

  testWidgets('主登录按钮是深圳大学登录并保留其他学校登录', (tester) async {
    await tester.pumpWidget(const GetMaterialApp(home: LoginPage()));
    await tester.pumpAndSettle();
    expect(find.text('深圳大学登录'), findsOneWidget);
    expect(find.text('其他学校登录'), findsOneWidget);
    expect(find.text('桂林电子科技大学登录'), findsNothing);
    expect(find.text('登录 肥龙的智慧校园'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('其他学校登录保持搜索式页面，不默认列出学校', (tester) async {
    await tester.pumpWidget(
      const GetMaterialApp(
        home: OrgSearchPage(
          credential: WebLoginCredential(
            username: '20260001',
            password: 'fixture-password',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('输入学校名称开始搜索'), findsOneWidget);
    expect(find.text('桂林电子科技大学'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
