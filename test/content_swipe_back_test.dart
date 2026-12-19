import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/routes/eh_page.dart';
import 'package:jhentai/src/utils/adaptive_page_route.dart';
import 'package:jhentai/src/widget/content_swipe_back.dart';
import 'package:jhentai/src/widget/native_glass_rail.dart';

void main() {
  for (final wide in [false, true]) {
    testWidgets('content swipes follow the route and preserve horizontal content (wide=$wide)', (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      final observer = NativeRailSwipeObserver();
      addTearDown(observer.dispose);
      final list = ScrollController(initialScrollOffset: 240);
      addTearDown(list.dispose);
      await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator,
        navigatorObservers: [observer],
        home: const Scaffold(body: Text('Results')),
      ));

      final page = EHPage(
        name: '/gallery',
        page: () => Scaffold(
          body: Column(children: [
            SizedBox(
              height: 100,
              child: ContentSwipeBackExclusion(
                child: ListView.builder(
                  controller: list,
                  scrollDirection: Axis.horizontal,
                  itemExtent: 150,
                  itemCount: 12,
                  itemBuilder: (_, index) => Text('Action $index'),
                ),
              ),
            ),
            const Expanded(child: Center(child: Text('Gallery'))),
          ]),
        ),
      );
      const settings = RouteSettings(name: '/gallery');
      final details = wide
          ? adaptivePageRoute<void>(
              page: page,
              settings: settings,
              compact: false,
              popGesture: false,
              wideInteractiveBack: true,
              wideTransition: Transition.fadeIn,
              wideDuration: const Duration(milliseconds: 250),
            )
          : GetPageRoute<void>(settings: settings, transition: Transition.cupertino, popGesture: true, page: page.page);
      navigator.currentState!.push(details);
      await tester.pumpAndSettle();

      await tester.dragFrom(const Offset(320, 70), const Offset(115, 0));
      await tester.pumpAndSettle();
      expect(details.isCurrent, isTrue);
      expect(list.offset, lessThan(240));
      await tester.dragFrom(const Offset(300, 260), const Offset(-170, 0));
      await tester.dragFrom(const Offset(300, 260), const Offset(0, 120));
      expect(NativeRailSwipeObserver.inProgress.value, isFalse);

      final cancelled = await tester.startGesture(const Offset(240, 260));
      await cancelled.moveBy(const Offset(90, 0));
      await cancelled.moveBy(const Offset(95, 0));
      await tester.pump();
      expect(NativeRailSwipeObserver.inProgress.value, isTrue);
      expect(details.animation!.value, lessThan(1));
      await cancelled.cancel();
      expect(NativeRailSwipeObserver.inProgress.value, isTrue);
      await tester.pumpAndSettle();
      expect(NativeRailSwipeObserver.inProgress.value, isFalse);
      expect(details.animation!.value, 1);

      final completed = await tester.startGesture(const Offset(240, 260));
      await completed.moveBy(const Offset(545, 0));
      await tester.pump();
      expect(details.animation!.value, lessThan(0.5));
      await completed.up();
      await tester.pumpAndSettle();
      expect(find.text('Gallery'), findsNothing);
      expect(find.text('Results'), findsOneWidget);
      expect(NativeRailSwipeObserver.inProgress.value, isFalse);
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
  }

  testWidgets('overlapping rail locks suppress native actions until the last gesture settles', (tester) async {
    const channel = MethodChannel('top.jtmonster.jhentai/system_rail');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final packets = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      packets.add(call);
      return null;
    });
    final rail = NativeRailController()..enabled = true;
    addTearDown(rail.dispose);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var taps = 0;
    rail.onReturn = () => taps++;
    rail.schedule();
    await tester.pump();

    Future<void> tap() =>
        messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(const MethodCall('tap', 'return')), (_) {});
    rail.setGestureLocked('navigation', true);
    rail.setGestureLocked('drawer', true);
    await tap();
    expect(taps, 0);
    rail.setGestureLocked('navigation', false);
    await tester.pump();
    await tap();
    expect(taps, 0);
    rail.setGestureLocked('drawer', false);
    await tester.pump();
    await tap();
    expect(taps, 1);
    expect(packets.where((call) => call.method == 'setGestureLocked').map((call) => call.arguments['locked']), [true, false]);
  });
}
