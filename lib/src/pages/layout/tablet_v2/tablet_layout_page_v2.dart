import 'package:jhentai/src/utils/native_window_geometry.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'dart:collection';

import '../../../utils/adaptive_pane_navigation.dart';
import '../../../utils/adaptive_pane_hero_controller.dart';
import '../../../utils/adaptive_page_route.dart';
import '../../../widget/adaptive_split_view.dart';
import '../../../widget/native_glass_rail.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/pages/layout/mobile_v2/mobile_layout_page_v2.dart';
import 'package:jhentai/src/widget/will_pop_interceptor.dart';

import '../../../config/ui_config.dart';
import '../../../routes/routes.dart';
import '../../../service/windows_service.dart';
import '../../../setting/preference_setting.dart';
import '../../../setting/style_setting.dart';
import '../../blank_page.dart';
import '../../home_page.dart';

class TabletLayoutPageV2 extends StatefulWidget {
  final bool compact;
  const TabletLayoutPageV2({super.key, this.compact = false});

  @override
  State<TabletLayoutPageV2> createState() => _TabletLayoutPageV2State();
}

class _TabletLayoutPageV2State extends State<TabletLayoutPageV2> {
  late final NavigatorObserver _leftObserver;
  late final NavigatorObserver _rightObserver;
  final _leftSwipeObserver = NativeRailSwipeObserver();
  final _rightSwipeObserver = NativeRailSwipeObserver();
  late final HeroController _leftHeroController;
  late final AdaptivePaneHeroController _rightHeroController;

  @override
  void initState() {
    super.initState();
    adaptivePaneNavigation.attach();
    _leftObserver = adaptivePaneNavigation.observer(AdaptivePane.left);
    _rightObserver = adaptivePaneNavigation.observer(AdaptivePane.right);
    _leftHeroController = MaterialApp.createMaterialHeroController();
    _rightHeroController = AdaptivePaneHeroController(adaptivePaneNavigation);
  }

  @override
  void dispose() {
    _leftSwipeObserver.dispose();
    _rightSwipeObserver.dispose();
    _leftHeroController.dispose();
    _rightHeroController.dispose();
    adaptivePaneNavigation.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    adaptivePaneNavigation.compact = widget.compact;
    return WillPopInterceptor(
      child: Scaffold(
        backgroundColor: UIConfig.backGroundColor(context),
        body: AnimatedBuilder(
          animation: adaptivePaneNavigation,
          builder: (context, _) => AdaptiveSplitView(
            compact: widget.compact,
            showRight: adaptivePaneNavigation.activePane == AdaptivePane.right,
            rightTransition: adaptivePaneNavigation.rightBoundaryRoute?.animation,
            rightRoute: adaptivePaneNavigation.rightBoundaryRoute,
            rightGestureInProgress: adaptivePaneNavigation.rightBoundaryRoute?.navigator?.userGestureInProgressNotifier,
            rightParallax: usesPhoneParallax(adaptivePaneNavigation.topPageRoute(AdaptivePane.left), adaptivePaneNavigation.rightBoundaryRoute),
            initialRatio: windowService.leftColumnWidthRatio,
            onRatioChanged: (ratio) => windowService.handleDoubleColumnResized(UnmodifiableListView([ratio, 1 - ratio])),
            dividerColor: UIConfig.layoutDividerColor(context),
            left: Listener(
              onPointerDown: (_) => adaptivePaneNavigation.focus(AdaptivePane.left),
              child: MediaQuery.removePadding(
                context: context,
                removeRight: !widget.compact,
                child: NativeWindowPane(trailing: widget.compact, child: _leftColumn()),
              ),
            ),
            right: Listener(
              onPointerDown: (_) => adaptivePaneNavigation.focus(AdaptivePane.right),
              child: MediaQuery.removePadding(
                context: context,
                removeLeft: !widget.compact,
                child: NativeWindowPane(trailing: true, child: _rightColumn()),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _leftColumn() {
    return Navigator(
      key: Get.nestedKey(leftV2),

      /// make sure controller is destroyed automatically and route args is passed properly
      observers: [GetObserver(null, leftRouting), _leftObserver, _leftHeroController, _leftSwipeObserver],
      onGenerateInitialRoutes: (_, __) => [
        GetPageRoute(
          settings: const RouteSettings(name: Routes.mobileLayoutV2),
          page: MobileLayoutPageV2.new,
          popGesture: true,
          transition: Transition.fadeIn,
          showCupertinoParallax: false,
        ),
      ],
      onGenerateRoute: (settings) {
        Get.routing.args = settings.arguments;
        Get.parameters = Get.routeTree.matchRoute(settings.name!).parameters;
        return adaptivePageRoute(
          settings: settings,
          page: Routes.pages.firstWhere((page) => settings.name!.split('?')[0] == page.name),
          compact: widget.compact,
          popGesture: preferenceSetting.enableSwipeBackGesture.isTrue,
          wideTransition: Routes.defaultTransition,
          wideDuration: UIConfig.defaultPageRouteTransitionDuration,
          wideParallax: true,
        );
      },
    );
  }

  Widget _rightColumn() {
    return Navigator(
      key: Get.nestedKey(rightV2),
      observers: [GetObserver(null, rightRouting), _rightObserver, _rightHeroController, _rightSwipeObserver],
      onGenerateInitialRoutes: (_, __) => [
        GetPageRoute(
          settings: const RouteSettings(name: Routes.blank),
          page: () => const AdaptivePanePlaceholder(wideChild: BlankPage()),
          popGesture: false,
          transition: Transition.fadeIn,
          showCupertinoParallax: false,
        ),
      ],
      onGenerateRoute: (settings) {
        Get.routing.args = settings.arguments;
        Get.parameters = Get.routeTree.matchRoute(settings.name!).parameters;
        final page = Routes.pages.firstWhere((page) => settings.name!.split('?')[0] == page.name);
        final geometry = NativeWindowGeometryScope.geometryOf(context);
        return adaptivePageRoute(
          settings: settings,
          page: page,
          compact: widget.compact,
          popGesture: widget.compact && preferenceSetting.enableSwipeBackGesture.isTrue,
          wideTransition: Transition.fadeIn,
          wideDuration: UIConfig.defaultPageRouteTransitionDuration,
          wideInteractiveBack: !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS && preferenceSetting.enableSwipeBackGesture.isTrue,
          wideNativeDetail: page.name == Routes.details && !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS &&
              geometry?.isDuoDevice == true && geometry?.supportsLiquidGlass == true && styleSetting.dashboardLiquidGlass.value,
        );
      },
    );
  }
}
