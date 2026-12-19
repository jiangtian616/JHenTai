import 'package:flutter/cupertino.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/extension/list_extension.dart';
import 'package:jhentai/src/pages/home_page.dart';
import 'package:jhentai/src/routes/eh_page.dart';
import 'package:jhentai/src/routes/routes.dart';
import 'package:jhentai/src/setting/style_setting.dart';

import '../model/jh_layout.dart';
import '../pages/details/details_page_logic.dart';
import '../service/native_browse_service.dart';
import 'adaptive_pane_navigation.dart';
import '../pages/layout/desktop/desktop_layout_page_logic.dart';
import '../pages/layout/mobile_v2/mobile_layout_page_v2_logic.dart';

bool get _mobileRootNavigation => styleSetting.isInMobileLayout && !adaptivePaneNavigation.mounted;

int? get _compactActiveNavigator {
  if (Get.key.currentState?.canPop() == true) {
    return null;
  }
  return adaptivePaneNavigation.activePane == AdaptivePane.right ? rightV2 : leftV2;
}

/// Route names identify the page type, not the gallery being displayed.
/// Hidden pane routes must not suppress navigation from the visible pane.
bool _sameGalleryAtTop(dynamic arguments) {
  if (arguments is! DetailsPageArgument || !isRouteAtTop(Routes.details)) {
    return false;
  }
  final previous = _mobileRootNavigation
      ? Get.arguments
      : adaptivePaneNavigation.mounted
          ? adaptivePaneNavigation.topPageRoute(AdaptivePane.right)?.settings.arguments
          : rightRouting.args;
  return previous is DetailsPageArgument && previous.galleryUrl.gid == arguments.galleryUrl.gid;
}

/// adaptive to different layout
Future<T?>? toRoute<T>(
  String routeName, {
  dynamic arguments,
  bool preventDuplicates = true,
  bool? offAllBefore,
  Map<String, String>? parameters,
  int? id,
}) {
  EHPage page = Routes.pages.firstWhere((page) => page.name == routeName);
  final galleryRoute = routeName == Routes.details;
  if (galleryRoute && preventDuplicates && _sameGalleryAtTop(arguments)) {
    return null;
  }
  // GetX only compares names. Gallery identity has already been checked above.
  final preventNamedDuplicates = galleryRoute ? false : preventDuplicates;

  if (NativeBrowseService.isActive &&
      arguments == null &&
      parameters == null &&
      NativeBrowseService.isNativeSettingSubpageRoute(routeName)) {
    return NativeBrowseService.pushNativeSettingSubpage(routeName).then<T?>((_) => null);
  }

  /// only one [Route]
  if (_mobileRootNavigation || NativeBrowseService.isActive || page.side == Side.fullScreen || id == fullScreen) {
    return Get.toNamed(
      routeName,
      arguments: arguments,
      preventDuplicates: preventNamedDuplicates,
      parameters: parameters,
    );
  }

  // Successful pushes update pane activity through the Navigator observer.
  // Focusing the old destination first would corrupt cross-pane back order.

  if (page.side == Side.left) {
    if (styleSetting.actualLayout == LayoutMode.desktop) {
      DesktopLayoutPageLogic logic = Get.find<DesktopLayoutPageLogic>();

      int? tabIndex = logic.state.icons.firstIndexWhereOrNull((icon) => icon.routeName == routeName);
      if (tabIndex != null) {
        logic.handleTapTabBarButton(tabIndex);
        return Future.value(null);
      } else {
        return Get.toNamed(
          routeName,
          arguments: arguments,
          id: left,
          parameters: parameters,
          preventDuplicates: preventNamedDuplicates,
        );
      }
    }

    /// left [Route]
    return Get.toNamed(
      routeName,
      arguments: arguments,
      id: styleSetting.isInV2Layout ? leftV2 : left,
      preventDuplicates: preventNamedDuplicates,
      parameters: parameters,
    );
  }

  if (!styleSetting.isInMobileLayout && (offAllBefore ?? page.offAllBefore)) {
    Get.until(
      (route) => route.settings.name == Routes.blank,
      id: styleSetting.isInV2Layout ? rightV2 : right,
    );

    Get.engine.addPostFrameCallback((_) {
      Get.toNamed(
        routeName,
        arguments: arguments,
        id: styleSetting.isInV2Layout ? rightV2 : right,
        parameters: parameters,
        preventDuplicates: preventNamedDuplicates,
      );
    });

    return null;
  }

  /// right [Route]
  if (preventNamedDuplicates && isRouteAtTop(routeName)) {
    return null;
  }

  return Get.toNamed(
    routeName,
    arguments: arguments,
    id: styleSetting.isInV2Layout ? rightV2 : right,
    parameters: parameters,
    preventDuplicates: preventNamedDuplicates,
  );
}

/// pop current route
void backRoute<T>({
  String? currentRoute,
  T? result,
  bool closeOverlays = false,
  bool canPop = true,
}) {
  Side side = Routes.pages.firstWhereOrNull((page) => page.name == currentRoute)?.side ?? Side.fullScreen;

  return Get.back(
    result: result,
    closeOverlays: closeOverlays,
    canPop: canPop,
    id: _mobileRootNavigation
        ? null
        : side == Side.left
            ? styleSetting.isInV2Layout
                ? leftV2
                : left
            : side == Side.right
                ? styleSetting.isInV2Layout
                    ? rightV2
                    : right
                : null,
  );
}

/// pop current active route triggered by esc or fifth button or system back button
void popLeftRoute<T>({
  T? result,
  bool closeOverlays = false,
  bool canPop = true,
}) {
  return Get.back(
    result: result,
    closeOverlays: closeOverlays,
    canPop: canPop,
    id: _mobileRootNavigation
        ? null
        : adaptivePaneNavigation.mounted && adaptivePaneNavigation.compact
            ? _compactActiveNavigator
            : styleSetting.isInV2Layout
                ? leftV2
                : left,
  );
}

/// pop current active right route triggered by esc or fifth button or system back button

void popRightRoute<T>({
  T? result,
  bool closeOverlays = false,
  bool canPop = true,
}) {
  return Get.back(
    result: result,
    closeOverlays: closeOverlays,
    canPop: canPop,
    id: _mobileRootNavigation
        ? null
        : adaptivePaneNavigation.mounted && adaptivePaneNavigation.compact
            ? _compactActiveNavigator
            : styleSetting.isInV2Layout
                ? rightV2
                : right,
  );
}

/// pop current route and push a new route
Future<T?>? offRoute<T>(
  String routeName, {
  dynamic arguments,
  bool preventDuplicates = true,
  Map<String, String>? parameters,
}) {
  Side side = Routes.pages.firstWhereOrNull((page) => page.name == routeName)?.side ?? Side.fullScreen;

  return Get.offNamed(
    routeName,
    arguments: arguments,
    id: _mobileRootNavigation
        ? null
        : side == Side.left
            ? styleSetting.isInV2Layout
                ? leftV2
                : left
            : side == Side.right
                ? styleSetting.isInV2Layout
                    ? rightV2
                    : right
                : null,
    preventDuplicates: preventDuplicates,
    parameters: parameters,
  );
}

/// pop routes until [predicate] match
void untilRoute({String? currentRoute, required RoutePredicate predicate}) {
  Side side = Routes.pages.firstWhereOrNull((page) => page.name == currentRoute)?.side ?? Side.fullScreen;

  return Get.until(
    predicate,
    id: _mobileRootNavigation
        ? null
        : side == Side.left
            ? styleSetting.isInV2Layout
                ? leftV2
                : left
            : side == Side.right
                ? styleSetting.isInV2Layout
                    ? rightV2
                    : right
                : null,
  );
}

/// Return to the dashboard from search, including when both panes have history.
void backFromSearchToHome() {
  if (adaptivePaneNavigation.mounted) {
    untilRoute2BlankPage();
  }
  untilRoute(
    currentRoute: Routes.mobileV2Search,
    predicate: (route) => route.isFirst && !route.willHandlePopInternally,
  );
  if (Get.isRegistered<MobileLayoutPageV2Logic>()) {
    Get.find<MobileLayoutPageV2Logic>().handleTapTabBarButtonByRouteName(Routes.dashboard);
  }
}

/// pop all pages in right screen if exists
void untilRoute2BlankPage() {
  if (Get.keys.containsKey(right) && Get.keys[right]?.currentContext != null) {
    Get.until((route) => route.settings.name == Routes.blank, id: right);
  }

  if (Get.keys.containsKey(rightV2) && Get.keys[rightV2]?.currentContext != null) {
    Get.until((route) => route.settings.name == Routes.blank, id: rightV2);
  }
}

/// pop all pages in right screen if exists
void untilRoute2DesktopHomePage() {
  Get.until((route) => route.settings.name == Routes.desktopHome, id: left);
}

/// check if route with [routeName] is at top
bool isRouteAtTop(String routeName) {
  Side side = Routes.pages.firstWhereOrNull((page) => page.name == routeName)?.side ?? Side.fullScreen;

  if (_mobileRootNavigation || side == Side.fullScreen) {
    return Get.currentRoute == routeName;
  }

  if (adaptivePaneNavigation.mounted && adaptivePaneNavigation.compact) {
    final pane = side == Side.left ? AdaptivePane.left : AdaptivePane.right;
    if (adaptivePaneNavigation.activePane != pane) {
      return false;
    }
  }

  if (side == Side.left) {
    if (styleSetting.actualLayout == LayoutMode.desktop) {
      DesktopLayoutPageLogic logic = Get.find<DesktopLayoutPageLogic>();
      return logic.state.icons[logic.state.selectedTabIndex].routeName == routeName || leftRouting.current == routeName;
    }
    return leftRouting.current == routeName;
  }

  return rightRouting.current == routeName;
}
