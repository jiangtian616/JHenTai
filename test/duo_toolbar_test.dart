import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:html/dom.dart' as dom;
import 'package:jhentai/src/model/gallery_comment.dart';
import 'package:jhentai/src/pages/details/comment/comment_page.dart';
import 'package:jhentai/src/routes/routes.dart';
import 'package:jhentai/src/setting/preference_setting.dart';
import 'package:jhentai/src/setting/style_setting.dart';
import 'package:jhentai/src/utils/native_window_geometry.dart';
import 'package:jhentai/src/widget/native_glass_rail.dart';
import 'package:jhentai/src/widget/native_window_chrome.dart';
import 'package:jhentai/src/widget/native_section_header.dart';
import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:jhentai/src/widget/reader_window_chrome.dart';

const viewport = Size(466, 678);

Future<NativeWindowGeometryController> duoGeometry(WidgetTester tester) async {
  final glass = styleSetting.dashboardLiquidGlass.value;
  styleSetting.dashboardLiquidGlass.value = true;
  final geometry = NativeWindowGeometryController()
    ..accept({
      'width': viewport.width,
      'height': viewport.height,
      'isDuoDevice': true,
      'supportsSystemRail': true,
      'safeArea': {'right': 84, 'top': 10},
      'statusBar': {'width': 466, 'height': 2},
    });
  addTearDown(() async {
    styleSetting.dashboardLiquidGlass.value = glass;
    geometry.dispose();
    await tester.binding.setSurfaceSize(null);
  });
  await tester.binding.setSurfaceSize(viewport);
  return geometry;
}

void main() {
  testWidgets('Hosted roots follow UIKit title center without extra Duo padding', (tester) async {
    final geometry = await duoGeometry(tester);
    geometry.accept({
      'width': viewport.width,
      'height': viewport.height,
      'isDuoDevice': true,
      'supportsLiquidGlass': true,
      'safeArea': {'right': 84, 'top': 10},
      'statusBar': {'width': 466, 'height': 2},
    });
    final center = ValueNotifier(34.0);
    addTearDown(center.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.iOS),
      home: NativeWindowGeometryScope(
        viewport: viewport,
        controller: geometry,
        child: NativeSectionHeader(
          notifier: center,
          child: NativeWindowScaffold(
            appBar: AppBar(title: const Text('Download')),
            body: const SizedBox.expand(),
          ),
        ),
      ),
    ));
    for (final y in [34.0, 48.0, 39.5]) {
      center.value = y;
      await tester.pumpAndSettle();
      expect(tester.getCenter(find.text('Download')).dy, closeTo(y, 0.51));
    }
  });

  testWidgets('Duo title keeps initial clearance and lets the list scroll behind it', (tester) async {
    final geometry = await duoGeometry(tester);
    geometry.accept({
      'width': viewport.width,
      'height': viewport.height,
      'isDuoDevice': true,
      'supportsLiquidGlass': true,
      'safeArea': {'right': 84, 'top': 10},
      'statusBar': {'width': 466, 'height': 2},
    });
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    const firstRow = ValueKey('first-row');
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.iOS),
      home: NativeWindowGeometryScope(
        viewport: viewport,
        controller: geometry,
        child: NativeWindowScaffold(
          appBar: AppBar(title: const Text('Title')),
          body: CustomScrollView(
            controller: scroll,
            slivers: const [
              NativeHeaderInset(),
              SliverToBoxAdapter(child: SizedBox(key: firstRow, height: 48)),
              SliverToBoxAdapter(child: SizedBox(height: 900)),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final title = find.byType(AppBar);
    final headerBottom = tester.getBottomLeft(title).dy;
    expect(tester.widget<AppBar>(title).backgroundColor, Colors.transparent);
    expect(tester.getTopLeft(find.byKey(firstRow)).dy, headerBottom);
    expect(tester.getTopLeft(find.byType(Viewport)).dy, 0);
    scroll.jumpTo(25);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(firstRow)).dy, headerBottom - 25);
    expect(tester.getBottomLeft(title).dy, headerBottom);

    styleSetting.dashboardLiquidGlass.value = false;
    await tester.pumpAndSettle();
    expect(tester.widget<AppBar>(title).forceMaterialTransparency, isFalse);
    expect(tester.getTopLeft(find.byType(Viewport)).dy, headerBottom);
    expect(scroll.offset, 25);
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(firstRow)).dy, headerBottom);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('comments use the rail return action only while moving toward the top', (tester) async {
    final geometry = await duoGeometry(tester);
    const channel = MethodChannel('top.jtmonster.jhentai/system_rail');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final packets = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      packets.add(call);
      return null;
    });
    final oldMode = preferenceSetting.hideScroll2TopButton.value;
    final themeColor = ValueNotifier<Color>(Colors.deepPurple);
    preferenceSetting.hideScroll2TopButton.value = Scroll2TopButtonModeEnum.scrollDown;
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      preferenceSetting.hideScroll2TopButton.value = oldMode;
      themeColor.dispose();
      Get.reset();
    });
    final comments = List.generate(
      30,
      (index) => GalleryComment(
        id: index,
        username: 'Author',
        score: '',
        scoreDetails: [],
        content: dom.Element.tag('div')..text = 'Comment $index',
        time: '2026-12-03 12:00',
        fromMe: false,
        votedUp: false,
        votedDown: false,
      ),
    );
    await tester.pumpWidget(GetMaterialApp(
      navigatorObservers: [NativeWindowRouteObserver()],
      builder: (_, child) => ValueListenableBuilder<Color>(
        valueListenable: themeColor,
        child: NativeWindowChrome(controller: geometry, child: child!),
        builder: (_, color, chrome) => Theme(data: ThemeData(colorSchemeSeed: color), child: chrome!),
      ),
      initialRoute: Routes.home,
      getPages: [
        GetPage(name: Routes.home, page: () => const Scaffold()),
        GetPage(name: Routes.comment, page: () => const CommentPage()),
      ],
    ));
    Get.toNamed(Routes.comment, arguments: comments);
    await tester.pumpAndSettle();

    final list = find.byType(ListView);
    final scroll = tester.widget<ListView>(list).controller!;
    final returnUpdates = () => packets.where((packet) => packet.method == 'setReturnAction');
    final navPackets = packets.where((packet) => packet.method == 'configure').length;
    scroll.jumpTo(350);
    await tester.pumpAndSettle();
    expect(returnUpdates(), isEmpty);
    final gesture = await tester.startGesture(tester.getCenter(list));
    await gesture.moveBy(const Offset(0, 50));
    await tester.pump();
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(returnUpdates().last.arguments['label'], 'Back to top');
    await messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(const MethodCall('tap', 'return')), (_) {});
    await tester.pumpAndSettle();
    expect(scroll.offset, scroll.position.minScrollExtent);
    expect(returnUpdates().last.arguments['label'], isNull);
    expect(packets.where((packet) => packet.method == 'configure'), hasLength(navPackets));
    expect(find.byKey(const ValueKey('add-gallery-comment')), findsNothing);
    final buttons = packets.lastWhere((packet) => packet.method == 'configure').arguments['buttons'] as List;
    expect(buttons.where((button) => button['id'] == 'addComment'), hasLength(1));
    themeColor.value = Colors.teal;
    await tester.pumpAndSettle();
    final tint = ThemeData(colorSchemeSeed: Colors.teal).colorScheme.primary.toARGB32();
    expect(packets.lastWhere((packet) => packet.method == 'configure').arguments['tint'], tint);
    styleSetting.dashboardLiquidGlass.value = false;
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('add-gallery-comment')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('reader close and reversal keep the Flutter back button out of the slide', (tester) async {
    final geometry = await duoGeometry(tester);
    const image = ValueKey('image');
    var open = true;
    late StateSetter update;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: NativeWindowGeometryScope(
      viewport: viewport,
      controller: geometry,
      child: ReaderWindowSession(
        immersiveMode: false,
        child: Stack(fit: StackFit.expand, children: [
          const ColoredBox(key: image, color: Colors.black),
          Positioned.fill(child: StatefulBuilder(builder: (_, setState) {
            update = setState;
            return NativeGlassRail(
              keepPlacementWhenEmpty: true,
              buttons: open ? [GlassRailButton('back', 'chevron.left', 'Back', () {})] : const [],
              builder: (_, useRail) => Stack(children: [
                ReaderTopMenu(
                  visible: open,
                  toolbarHeight: 56,
                  appBar: AppBar(automaticallyImplyLeading: false, leading: useRail ? null : const BackButton()),
                ),
              ]),
            );
          })),
        ]),
      ),
    ))));
    await tester.pumpAndSettle();
    final original = tester.getRect(find.byKey(image));
    update(() => open = false);
    await tester.pump();
    expect(find.byType(BackButton), findsNothing);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(BackButton), findsNothing);
    update(() => open = true);
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsNothing);
    expect(tester.getRect(find.byKey(image)), original);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('top actions and a reactive slot join the native rail and keep their callbacks', (tester) async {
    final geometry = await duoGeometry(tester);
    const channel = MethodChannel('top.jtmonster.jhentai/system_rail');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final configurations = <Map>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'configure') configurations.add(call.arguments as Map);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    int? selected;
    var presses = 0;
    var drawerPresses = 0;
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [NativeWindowRouteObserver()],
      builder: (_, child) => NativeWindowChrome(controller: geometry, child: child!),
      home: NativeWindowScaffold(
          appBar: AppBar(leading: IconButton(icon: const Icon(Icons.menu), onPressed: () => drawerPresses++), actions: [
        IconButton(tooltip: 'Jump', onPressed: () => presses++, icon: const Icon(Icons.send)),
        PopupMenuButton<int>(
          initialValue: 2,
          onSelected: (value) => selected = value,
          itemBuilder: (_) => const [
            PopupMenuItem(value: 1, child: Center(child: Text('Total'))),
            PopupMenuItem(value: 2, child: Text('Today')),
          ],
        ),
        NativeToolbarControl(id: 'order', child: IconButton(tooltip: 'Sort', onPressed: () => presses++, icon: const Icon(Icons.sort))),
      ])),
    ));
    await tester.pumpAndSettle();
    final buttons = configurations.last['buttons'] as List;
    expect(buttons.map((button) => button['id']), containsAll(['headerAction0', 'headerAction1', 'order']));
    expect(buttons.map((button) => button['id']), isNot(contains('headerLeading')));
    await tester.tap(find.byIcon(Icons.menu));
    expect(drawerPresses, 1);
    final menu = buttons.firstWhere((button) => button['id'] == 'headerAction1')['menu'] as List;
    expect(menu.last['selected'], isTrue);
    expect(find.byType(PopupMenuButton<int>), findsNothing);
    Future<void> tap(String id) =>
        messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(MethodCall('tap', id)), (_) {});
    await tap('headerAction0');
    await tap('order');
    await tap('headerAction1:menu:0');
    expect(presses, 2);
    expect(selected, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
