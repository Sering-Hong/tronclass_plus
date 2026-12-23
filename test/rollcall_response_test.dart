import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tronclass/data/service/tronclass.dart';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:tronclass/data/get_storage.dart';
import 'package:tronclass/path.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    applicationSupportDirectory = await Directory.systemTemp.createTemp(
      'campus-api-',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => applicationSupportDirectory.path,
        );
    await initGetStorage();
  });
  tearDownAll(() async {
    await applicationSupportDirectory.delete(recursive: true);
  });
  for (final code in [200, 401, 500]) {
    test('response $code', () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: code,
                data: {'rollcalls': []},
              ),
            );
          },
        ),
      );
      final result = TronClassService.getRollcalls(dio);
      if (code == 200) {
        expect((await result).rollcalls, isEmpty);
      } else {
        await expectLater(result, throwsFormatException);
      }
    });
  }
}
