import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/routes/routes.dart';
import 'package:jhentai/src/widget/native_window_chrome.dart';

void main() {
  testWidgets(
      'a Flutter route covers UIKit until navigation returns to the native home',
      (tester) async {
    const channel = MethodChannel('jhentai/native_browse');
    final messenger = tester.binding.defaultBinaryMessenger;
    final coverPackets = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'setFlutterCover');
      coverPackets.add(Map<Object?, Object?>.of(call.arguments as Map));
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      navigatorObservers: [NativeWindowRouteObserver()],
      home: const SizedBox(),
      routes: {
        Routes.setting: (_) => const SizedBox(),
        Routes.lock: (_) => const SizedBox(),
      },
    ));
    final nav = navigator.currentState!;
    nav.pushNamed(Routes.setting);
    await tester.pumpAndSettle();
    nav.pushNamed(Routes.lock);
    await tester.pumpAndSettle();
    nav.pop();
    await tester.pumpAndSettle();
    nav.pop();
    await tester.pumpAndSettle();

    expect(coverPackets, [
      {'route': false, 'lock': false, 'routeName': Routes.home},
      {'route': true, 'lock': false, 'routeName': Routes.setting},
      {'route': true, 'lock': true, 'routeName': Routes.lock},
      {'route': true, 'lock': false, 'routeName': Routes.setting},
      {'route': false, 'lock': false, 'routeName': Routes.home},
    ]);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
}
