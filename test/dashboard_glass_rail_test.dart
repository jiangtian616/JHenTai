import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/model/jh_layout.dart';
import 'package:jhentai/src/model/search_config.dart';
import 'package:jhentai/src/pages/search/quick_search/quick_search_page.dart';
import 'package:jhentai/src/routes/routes.dart';
import 'package:jhentai/src/service/quick_search_service.dart';
import 'package:jhentai/src/setting/style_setting.dart';
import 'package:jhentai/src/utils/native_window_geometry.dart';
import 'package:jhentai/src/widget/native_glass_rail.dart';
import 'package:jhentai/src/widget/native_window_chrome.dart';

void main() {
  test('closing one quick-search drawer does not release another owner', () {
    final controller = NativeWindowGeometryController();
    addTearDown(controller.dispose);
    final firstDrawer = Object();
    final secondDrawer = Object();
    controller.setQuickSearchDrawerVisible(firstDrawer, true);
    controller.setQuickSearchDrawerVisible(secondDrawer, true);
    controller.setQuickSearchDrawerVisible(firstDrawer, false);
    expect(controller.quickSearchDrawerVisible.value, isTrue);
    controller.setQuickSearchDrawerVisible(secondDrawer, false);
    expect(controller.quickSearchDrawerVisible.value, isFalse);
  });

  test('drawer status suppression keeps the app rail stable until icons are restored', () {
    const size = Size(466, 678);
    final controller = NativeWindowGeometryController();
    addTearDown(controller.dispose);
    final owner = Object();
    Map<String, Object> packet({bool hidden = false, bool wide = false, bool readerImmersive = false}) => {
          'width': wide ? 951 : 466,
          'height': wide ? 669 : 678,
          'horizontalBars': wide,
          'statusBarHidden': hidden,
          'supportsLiquidGlass': true,
          'isDuoDevice': true,
          'supportsSystemRail': !wide,
          'readerImmersive': readerImmersive,
          'safeArea': {'top': hidden ? 0 : 10, 'right': hidden ? 0 : 84, 'bottom': 34},
          'statusBar': hidden ? <String, int>{} : {'width': 466, 'height': 2},
        };
    controller.accept(packet());
    final before = controller.actionGeometry(size)!.rightRail;
    expect(before, isNotNull);
    controller.setQuickSearchDrawerVisible(owner, true);
    controller.reportQuickSearchDrawerEdge(owner, 458);
    expect(controller.quickSearchDrawerEdge.value, 458);
    controller.reportQuickSearchDrawerEdge(owner, 438);
    controller.accept(packet(hidden: true));
    expect(controller.value!.rightRail, isNull);
    expect(controller.actionGeometry(size)!.rightRail, before);
    expect(controller.drawerBackgroundGeometry(size)!.safeArea, const EdgeInsets.fromLTRB(0, 10, 84, 34));
    controller.accept(packet(hidden: true, wide: true));
    expect(controller.actionGeometry(const Size(951, 669))!.rightRail, isNull);
    expect(controller.drawerBackgroundGeometry(const Size(951, 669)), isNull);
    controller.accept(packet(hidden: true));
    controller.setQuickSearchDrawerVisible(owner, false);
    expect(controller.quickSearchDrawerEdge.value, isNull);
    expect(controller.actionGeometry(size)!.rightRail, before);
    controller.accept(packet());
    controller.accept(packet(hidden: true, readerImmersive: true));
    expect(controller.actionGeometry(size)!.rightRail, isNull);
  });

  testWidgets('selecting a quick search closes the drawer before enabling the results rail', (tester) async {
    const size = Size(466, 678);
    const channel = MethodChannel('top.jtmonster.jhentai/system_rail');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final packets = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      packets.add(call);
      return null;
    });
    final geometry = NativeWindowGeometryController()
      ..accept({
        'width': size.width,
        'height': size.height,
        'isDuoDevice': true,
        'supportsSystemRail': true,
        'safeArea': {'right': 84, 'top': 10},
        'statusBar': {'width': 466, 'height': 2},
      });

    final originalLayout = styleSetting.actualLayout;
    final originalGlass = styleSetting.dashboardLiquidGlass.value;
    final originalQuickSearch = quickSearchService;
    quickSearchService = Get.put(QuickSearchService());
    quickSearchService.quickSearchConfigs['Preset'] = SearchConfig.nonHOnly();
    styleSetting.actualLayout = LayoutMode.mobileV2;
    styleSetting.dashboardLiquidGlass.value = true;
    await tester.binding.setSurfaceSize(size);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      geometry.dispose();
      Get.reset();
      quickSearchService = originalQuickSearch;
      styleSetting.actualLayout = originalLayout;
      styleSetting.dashboardLiquidGlass.value = originalGlass;
      await tester.binding.setSurfaceSize(null);
    });

    final scaffold = GlobalKey<ScaffoldState>();
    var buttonTaps = 0;
    await tester.pumpWidget(GetMaterialApp(
      navigatorObservers: [NativeWindowRouteObserver()],
      builder: (_, child) => NativeWindowChrome(controller: geometry, child: child!),
      initialRoute: Routes.home,
      getPages: [
        GetPage(
          name: Routes.home,
          page: () =>
              NativeRailRouteContent(child: Scaffold(key: scaffold, endDrawer: const QuickSearchDrawer(), body: const Text('Home'))),
        ),
        GetPage(
          name: Routes.mobileV2Search,
          page: () => NativeGlassRail(
            buttons: [GlassRailButton('results', 'magnifyingglass', 'Search', () => buttonTaps++)],
            builder: (_, useRail) => Scaffold(body: Text(useRail ? 'Results' : 'Flutter toolbar')),
          ),
        ),
      ],
    ));
    await tester.pumpAndSettle();
    final homeConfiguration = packets.lastWhere((call) => call.method == 'configure').arguments as Map;
    scaffold.currentState!.openEndDrawer();
    await tester.pumpAndSettle();
    expect(geometry.quickSearchDrawerVisible.value, isTrue);

    await tester.tap(find.text('Preset'));
    await tester.tap(find.text('Preset'));
    await tester.pump();
    expect(find.text('Results'), findsNothing);
    await tester.pumpAndSettle();

    expect(find.text('Results'), findsOneWidget);
    expect(geometry.quickSearchDrawerVisible.value, isFalse);
    final position = packets.lastWhere((call) => call.method == 'setDrawerPosition').arguments as Map;
    final configuration = packets.lastWhere((call) => call.method == 'configure').arguments as Map;
    expect(position['edge'], isNull);
    expect((configuration['buttons'] as List).single['id'], 'results');
    expect(configuration['route'], isNot(homeConfiguration['route']));
    await messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(const MethodCall('tap', 'results')), (_) {});
    expect(buttonTaps, 1);

    showDialog<void>(
      context: tester.element(find.text('Results')),
      builder: (_) => const AlertDialog(content: Text('Filter')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Filter'), findsOneWidget);
    final underPopup = packets.lastWhere((call) => call.method == 'configure').arguments as Map;
    expect(underPopup['buttons'], configuration['buttons']);
    await messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(const MethodCall('tap', 'results')), (_) {});
    expect(buttonTaps, 1);
    Get.back<void>();
    await tester.pumpAndSettle();
    await messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(const MethodCall('tap', 'results')), (_) {});
    expect(buttonTaps, 2);

    final result = tester.element(find.text('Results'));
    final navigator = Navigator.of(result);
    final route = ModalRoute.of(result)!;
    // Drive the same Flutter route animation used by the two back recognizers.
    // ignore: invalid_use_of_protected_member
    final animation = route.controller!;
    final beforeDrag = packets.where((call) => call.method == 'configure').length;
    navigator.didStartUserGesture();
    animation.value = .65;
    await tester.pump();
    expect(packets.where((call) => call.method == 'configure'), hasLength(beforeDrag));
    animation.value = 1;
    navigator.didStopUserGesture();
    await tester.pumpAndSettle();
    expect(packets.where((call) => call.method == 'configure'), hasLength(beforeDrag));
    expect(find.text('Results'), findsOneWidget);

    navigator.didStartUserGesture();
    animation.value = .35;
    navigator.pop<void>();
    await tester.pump();
    expect(navigator.userGestureInProgress, isTrue);
    final exiting = packets.lastWhere((call) => call.method == 'configure').arguments as Map;
    expect(exiting['buttons'], isEmpty);
    expect(exiting['route'], homeConfiguration['route']);
    expect(packets.where((call) => call.method == 'configure'), hasLength(beforeDrag + 1));
    navigator.didStopUserGesture();
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    expect(geometry.quickSearchDrawerVisible.value, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('system rail updates/clears tabs and keeps the current page actions', (tester) async {
    const size = Size(466, 678);
    const channel = MethodChannel('top.jtmonster.jhentai/system_rail');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final geometry = NativeWindowGeometryController();
    final controller = NativeRailController()..enabled = true;
    final showMenu = ValueNotifier(true);
    final selected = ValueNotifier(0);
    var returnTaps = 0;
    var showReturn = true;
    controller.returnLabel = 'Back to top';
    controller.returnAvailable = () => showReturn && selected.value == 0;
    controller.onReturn = () => returnTaps++;
    final section = ValueNotifier('featured');
    final packets = <Map<Object?, Object?>>[];
    final drawerPositions = <Map<Object?, Object?>>[];
    final returnUpdates = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map<Object?, Object?>;
      if (call.method == 'configure') packets.add(args);
      if (call.method == 'setDrawerPosition') drawerPositions.add(args);
      if (call.method == 'setReturnAction') returnUpdates.add(args);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      geometry.dispose();
      controller.dispose();
      showMenu.dispose();
      selected.dispose();
      section.dispose();
      styleSetting.dashboardLiquidGlass.value = false;
    });
    styleSetting.dashboardLiquidGlass.value = true;
    geometry.accept({
      'width': 466,
      'height': 678,
      'supportsSystemRail': true,
    });
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(MaterialApp(
      home: NativeWindowGeometryScope(
        viewport: size,
        controller: geometry,
        child: NativeRailScope(
          controller: controller,
          child: AnimatedBuilder(
            animation: Listenable.merge([showMenu, selected, section]),
            builder: (_, child) => NativeGlassRail(
              section: section.value,
              tabs: showMenu.value
                  ? NativeRailTabs(
                      labels: const ['Home', 'Downloads', 'Settings'],
                      selected: selected.value,
                      onSelected: (value) => selected.value = value,
                    )
                  : null,
              buttons: section.value == 'featured'
                  ? [GlassRailButton('search', 'magnifyingglass', 'Search', () {})]
                  : [
                      GlassRailButton('sort', 'ellipsis', 'Sort', () {}, menu: [GlassRailMenuAction('popular', 'Popular', '', () {})])
                    ],
              builder: (_, usesRail) => Text(usesRail ? 'system' : 'flutter'),
            ),
          ),
        ),
      ),
    ));
    expect(packets.last['tabs'], hasLength(3));
    expect(packets.last['selected'], 0);
    expect(returnUpdates.last['label'], 'Back to top');
    final navPackets = packets.length;
    showReturn = false;
    controller.schedule();
    await tester.pump();
    expect(returnUpdates.last['label'], isNull);
    expect(packets, hasLength(navPackets));
    showReturn = true;
    controller.schedule();
    await tester.pump();
    expect(returnUpdates.last['label'], 'Back to top');
    expect(packets, hasLength(navPackets));
    await messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(const MethodCall('tap', 'tab:2')), (_) {});
    await tester.pump();
    expect(packets.last['selected'], 2);
    expect(returnUpdates.last['label'], isNull);
    await messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(const MethodCall('tap', 'return')), (_) {});
    expect(returnTaps, 0);
    showMenu.value = false;
    await tester.pump();
    expect(packets.last['tabs'], isEmpty);
    expect(packets.last['buttons'], hasLength(1));

    controller.setDrawerPosition(420, 418);
    await tester.pump();
    expect(drawerPositions.last['edge'], 420);
    expect(packets.last['buttons'], hasLength(1));
    controller.setDrawerPosition(null, null);
    await tester.pump();
    expect(drawerPositions.last['edge'], isNull);
    expect(packets.last['buttons'], hasLength(1));

    final countBeforeSection = packets.length;
    final routeBeforeSection = packets.last['route'];
    section.value = 'ranking';
    await tester.pump();
    expect(packets, hasLength(countBeforeSection + 1));
    expect(packets.last['route'], routeBeforeSection);
    expect(packets.last['section'], 'ranking');
    expect((packets.last['buttons'] as List).map((item) => (item as Map)['id']), ['sort']);

    controller.enabled = false;
    geometry.accept({'width': 466, 'height': 678, 'horizontalBars': true});
    await tester.pump();
    expect(find.text('flutter'), findsOneWidget);
    expect(packets.last['buttons'], isEmpty);
  });
}
