import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/pages/setting/download/setting_download_page.dart';
import 'package:jhentai/src/setting/download_setting.dart';

void main() {
  testWidgets('tapping the macOS single-image directory opens the picker', (tester) async {
    final original = downloadSetting;
    downloadSetting = DownloadSetting()
      ..defaultDownloadPath = '/example/download'
      ..downloadPath = '/example/download'.obs
      ..defaultExtraGalleryScanPath = '/example/local'
      ..extraGalleryScanPath = <String>[].obs
      ..singleImageSavePath = '/example/save'.obs;

    const channel = MethodChannel('jhentai/single_image_save_directory');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return '/example/chosen';
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      downloadSetting = original;
    });

    await tester.pumpWidget(const GetMaterialApp(home: SettingDownloadPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'singleImageSavePath'));
    await tester.pumpAndSettle();

    expect(calls, ['choose']);
    expect(downloadSetting.singleImageSavePath.value, '/example/chosen');
  }, skip: !Platform.isMacOS);
}
