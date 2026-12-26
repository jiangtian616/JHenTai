import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/pages/setting/advanced/setting_advanced_page.dart';
import 'package:jhentai/src/pages/setting/download/setting_download_page.dart';
import 'package:jhentai/src/service/log.dart';
import 'package:jhentai/src/service/path_service.dart';
import 'package:jhentai/src/setting/download_setting.dart';

void main() {
  setUp(() {
    downloadSetting.downloadPath = 'downloads'.obs;
    downloadSetting.singleImageSavePath = 'images'.obs;
    pathService.tempDir = Directory('test/empty');
    log.logDirPath = 'test/empty/logs';
  });

  for (final entry in const {
    'restoreTasksAutomatically': SettingDownloadPage(),
    'exportData': SettingAdvancedPage(),
  }.entries) {
    testWidgets('${entry.key} scrolls above the Android navigation bar', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(480, 520);
      tester.view.padding = tester.view.viewPadding = const FakeViewPadding(bottom: 48);

      await tester.pumpWidget(MaterialApp(home: entry.value));
      final tile = find.widgetWithText(ListTile, entry.key);
      await tester.scrollUntilVisible(tile, 300);
      await tester.pump();

      final navigationBarTop = tester.view.physicalSize.height - tester.view.padding.bottom;
      expect(tester.getBottomLeft(tile).dy, lessThanOrEqualTo(navigationBarTop));
      expect(find.text(entry.key).hitTestable(), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
}
