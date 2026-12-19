import 'dart:async';

import 'package:jhentai/src/utils/native_window_geometry.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/utils/toast_util.dart';
import 'package:jhentai/src/routes/routes.dart';
import 'package:jhentai/src/widget/native_window_chrome.dart';

void main() {
  const channel = MethodChannel('jhentai/native_browse');
  const ios = TargetPlatformVariant({TargetPlatform.iOS});

  testWidgets('native toast uses original message, duration and position exactly once', (tester) async {
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    toast('取消收藏成功', isCenter: false);
    await tester.pump();
    expect(calls.single.method, 'showToast');
    expect(calls.single.arguments, {'text': '取消收藏成功', 'center': false, 'short': true});
    toast('已复制', isShort: false);
    await tester.pump();
    expect(calls.last.arguments, {'text': '已复制', 'center': true, 'short': false});
    expect(calls, hasLength(2));
  }, variant: ios);

  testWidgets('reader settings and interrupted dialog restore their parent before home', (tester) async {
    final routes = <String?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setFlutterCover') {
        routes.add(call.arguments['routeName'] as String?);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: key,
      navigatorObservers: [NativeWindowRouteObserver()],
      home: const SizedBox(),
      routes: {Routes.read: (_) => const SizedBox(), Routes.settingRead: (_) => const SizedBox()},
    ));
    final nav = key.currentState!;
    nav.pushNamed(Routes.read);
    await tester.pumpAndSettle();
    nav.pushNamed(Routes.settingRead);
    await tester.pumpAndSettle();
    final result = showDialog<bool>(context: nav.overlay!.context, builder: (_) => const AlertDialog(title: Text('确认')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    await tester.tapAt(const Offset(10, 20));
    await tester.pumpAndSettle();
    expect(find.text('确认'), findsNothing);
    expect(await result, isNull);
    nav.pop();
    await tester.pumpAndSettle();
    nav.pop();
    await tester.pumpAndSettle();
    expect(routes, [Routes.home, Routes.read, Routes.settingRead, null, Routes.settingRead, Routes.read, Routes.home]);
  }, variant: ios);

  testWidgets('coalesces window reads and logs only a changed geometry', (tester) async {
    final initial = Completer<Map<String, Object?>>();
    final messenger = tester.binding.defaultBinaryMessenger;
    const geometry = NativeWindowGeometryController.channel;
    const packet = {'width': 951.0, 'height': 669.0, 'horizontalBars': false};
    var reads = 0;
    var changes = 0;
    messenger.setMockMethodCallHandler(geometry, (call) async {
      if (call.method != 'getGeometry') {
        return null;
      }
      if (++reads == 1) {
        return initial.future;
      }
      return packet;
    });
    final controller = NativeWindowGeometryController(onDiagnostic: (_) => changes++);
    addTearDown(() {
      controller.dispose();
      messenger.setMockMethodCallHandler(geometry, null);
    });
    controller.start();
    for (var i = 0; i < 100; i++) {
      controller.refresh();
    }
    initial.complete({'width': 465.0, 'height': 678.0});
    await tester.pump();
    expect(reads, 2);
    expect(controller.value?.size, const Size(951, 669));
    for (var i = 0; i < 100; i++) {
      controller.accept(packet);
    }
    expect(changes, 1);
    controller.accept({'width': 465.0, 'height': 678.0});
    expect(changes, 2);
  }, variant: ios);
}
