import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/setting/style_setting.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pure black darkens the page surface and preserves the seeded colors', () {
    final style = StyleSetting();
    final darkBefore = style.themeFor(Brightness.dark);
    final lightBefore = style.themeFor(Brightness.light);

    style.pureBlackBackground.value = true;
    final dark = style.themeFor(Brightness.dark);
    final light = style.themeFor(Brightness.light);

    expect(dark.scaffoldBackgroundColor, Colors.black);
    expect(dark.colorScheme.surface, Colors.black);
    expect(dark.colorScheme.primary, darkBefore.colorScheme.primary);
    expect(dark.colorScheme.onSurface, darkBefore.colorScheme.onSurface);
    expect(dark.colorScheme.surfaceContainerHigh, darkBefore.colorScheme.surfaceContainerHigh);
    expect(dark.dialogTheme.backgroundColor, darkBefore.dialogTheme.backgroundColor);
    expect(light.colorScheme.surface, lightBefore.colorScheme.surface);
    expect(light.scaffoldBackgroundColor, lightBefore.scaffoldBackgroundColor);
  });

  test('pure black survives serialization and older settings default to off', () {
    final style = StyleSetting()..pureBlackBackground.value = true;
    final restored = StyleSetting()..applyBeanConfig(style.toConfigString());
    expect(restored.pureBlackBackground.value, isTrue);

    final oldConfig = jsonDecode(style.toConfigString()) as Map<String, dynamic>;
    oldConfig.remove('pureBlackBackground');
    restored.applyBeanConfig(jsonEncode(oldConfig));
    expect(restored.pureBlackBackground.value, isFalse);
  });

  testWidgets('toggling pure black updates an already visible dark page', (tester) async {
    final style = StyleSetting();
    addTearDown(Get.reset);
    await tester.pumpWidget(GetMaterialApp(
      themeMode: ThemeMode.dark,
      theme: style.themeFor(Brightness.light),
      darkTheme: style.themeFor(Brightness.dark),
      onReady: style.doAfterBeanReady,
      home: const Scaffold(body: Text('Test page')),
    ));
    await tester.pumpAndSettle();
    final page = tester.element(find.text('Test page'));
    final original = Theme.of(page).scaffoldBackgroundColor;
    expect(original, isNot(Colors.black));

    style.pureBlackBackground.value = true;
    await tester.pumpAndSettle();
    expect(Theme.of(page).scaffoldBackgroundColor, Colors.black);

    style.pureBlackBackground.value = false;
    await tester.pumpAndSettle();
    expect(Theme.of(page).scaffoldBackgroundColor, original);
  });
}
