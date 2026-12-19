import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import '../routes/routes.dart';
import '../service/native_browse_service.dart';
import '../setting/style_setting.dart';
import '../utils/adaptive_pane_navigation.dart';
import '../utils/native_window_geometry.dart';
import 'native_glass_rail.dart';

final _rootRouteChanges = ValueNotifier<Route<dynamic>?>(null);

/// Root routes can cover a nested navigator without changing its current route.
class NativeWindowRouteObserver extends NativeRailSwipeObserver {
  static const _railChannel = MethodChannel('top.jtmonster.jhentai/system_rail');
  (bool, bool, String?)? _flutterCover;
  ModalRoute<dynamic>? _coverRoute;
  Animation<double>? _coverAnimation;
  bool _coverActive = false;

  static bool _isRootName(String? name) =>
      name == Routes.home || name == Routes.setting || name == Routes.download;

  static void _sendBottomCover(double? progress, {required bool hidden}) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    unawaited(_railChannel.invokeMethod<void>('setRouteBottomCover', {
      'progress': progress,
      'hidden': hidden,
    }).catchError((Object _) {}));
  }

  void _detachCoverAnimation({bool? clearHidden}) {
    final anim = _coverAnimation;
    if (anim != null) {
      anim.removeListener(_onCoverTick);
      anim.removeStatusListener(_onCoverStatus);
    }
    _coverAnimation = null;
    _coverRoute = null;
    if (_coverActive && clearHidden != null) {
      _coverActive = false;
      _sendBottomCover(null, hidden: clearHidden);
    }
  }

  void _onCoverTick() {
    final anim = _coverAnimation;
    final route = _coverRoute;
    if (anim == null || route == null) return;
    final status = anim.status;
    if (status == AnimationStatus.completed || status == AnimationStatus.dismissed) return;
    final interactive = route.navigator?.userGestureInProgress == true;
    final double curved;
    if (interactive) {
      curved = anim.value.clamp(0.0, 1.0);
    } else if (status == AnimationStatus.forward) {
      curved = Curves.fastLinearToSlowEaseIn.transform(anim.value.clamp(0.0, 1.0));
    } else {
      curved = Curves.fastLinearToSlowEaseIn.flipped.transform(anim.value.clamp(0.0, 1.0));
    }
    final edge = (1.0 - curved).clamp(0.0, 1.0);
    _coverActive = true;
    _sendBottomCover(edge, hidden: status == AnimationStatus.forward);
  }

  void _scheduleRemoveBackingSettingRoute() {
    final backing = NativeBrowseService.backingSettingRoute;
    if (backing == null || !backing.isCurrent || backing.navigator == null) return;
    NativeBrowseService.clearBackingSettingRoute(backing);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (backing.isCurrent && backing.navigator != null) {
        backing.navigator!.removeRoute(backing);
        unawaited(NativeBrowseService.updateNavigationSettings());
      }
    });
  }

  void _onCoverStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      if (_coverActive) {
        _coverActive = false;
        _sendBottomCover(null, hidden: true);
      }
    } else if (status == AnimationStatus.dismissed) {
      _detachCoverAnimation(clearHidden: false);
      _scheduleRemoveBackingSettingRoute();
    } else {
      _onCoverTick();
    }
  }

  void _attachCoverAnimation(ModalRoute<dynamic> route) {
    final anim = route.animation;
    if (anim == null) return;
    if (identical(_coverRoute, route) && identical(_coverAnimation, anim)) return;
    _detachCoverAnimation();
    _coverRoute = route;
    _coverAnimation = anim;
    anim.addListener(_onCoverTick);
    anim.addStatusListener(_onCoverStatus);
    _onCoverTick();
  }

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    _rootRouteChanges.value = topRoute;
    final name = topRoute.settings.name?.split('?').first;
    final previousName = previousTopRoute?.settings.name?.split('?').first;

    if (topRoute is PageRoute<dynamic> && !_isRootName(name) && _isRootName(previousName)) {
      _attachCoverAnimation(topRoute);
    } else if (_isRootName(name) &&
        previousTopRoute is PageRoute<dynamic> &&
        identical(previousTopRoute, _coverRoute)) {
      // Popping back to a root: keep listening until the reverse animation dismisses.
      if (_coverAnimation?.status == AnimationStatus.dismissed) {
        _onCoverStatus(AnimationStatus.dismissed);
      }
    } else if (_isRootName(name)) {
      _detachCoverAnimation(clearHidden: false);
      if (previousName != null && !_isRootName(previousName)) {
        _scheduleRemoveBackingSettingRoute();
      }
    }

    final cover = (name != Routes.home, name == Routes.lock, name);
    if (cover == _flutterCover) return;
    _flutterCover = cover;
    if (_flutterCover == cover) {
      unawaited(NativeBrowseService.setFlutterCover(route: cover.$1, lock: cover.$2, routeName: cover.$3));
    }
  }
}

class _ScrollTarget {
  final State state;
  bool visible;
  VoidCallback onPressed;
  _ScrollTarget(this.state, this.visible, this.onPressed);

  bool get available => visible && nativeRailPageIsVisible(state);
}

class _ScrollTargets extends ChangeNotifier {
  final entries = <State, _ScrollTarget>{};
  _ScrollTarget? active;
  bool pending = false;
  bool alive = true;
  void schedule() {
    if (pending || !alive) {
      return;
    }
    pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      pending = false;
      if (!alive) {
        return;
      }
      final available = entries.values.where((entry) => entry.available);
      final next = available.isEmpty ? null : available.last;
      if (next != active) {
        active = next;
        notifyListeners();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    alive = false;
    super.dispose();
  }
}

class _ScrollTargetScope extends InheritedWidget {
  final _ScrollTargets targets;
  const _ScrollTargetScope({required this.targets, required super.child});
  @override
  bool updateShouldNotify(_ScrollTargetScope oldWidget) => oldWidget.targets != targets;
}

/// Placed at the app builder, outside nested navigators and their safe areas.
class NativeWindowChrome extends StatefulWidget {
  final Widget child;
  final NativeWindowGeometryController? controller;
  final ValueChanged<Map<dynamic, dynamic>>? onDiagnostic;
  const NativeWindowChrome({super.key, required this.child, this.controller, this.onDiagnostic});
  @override
  State<NativeWindowChrome> createState() => _NativeWindowChromeState();
}

class _NativeWindowChromeState extends State<NativeWindowChrome> with WidgetsBindingObserver {
  late final controller = widget.controller ?? NativeWindowGeometryController(onDiagnostic: widget.onDiagnostic);
  final targets = _ScrollTargets();
  final railController = NativeRailController();
  bool foreground = true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _rootRouteChanges.addListener(_routeChanged);
    adaptivePaneNavigation.compactTopRoute.addListener(_routeChanged);
    NativeRailSwipeObserver.inProgress.addListener(_swipeChanged);
    controller.quickSearchDrawerVisible.addListener(_drawerVisibilityChanged);
    controller.quickSearchDrawerEdge.addListener(_drawerMoved);
    controller.start();
  }

  void _swipeChanged() {
    final swipe = NativeRailSwipeObserver.inProgress;
    controller.setPageSwipeInProgress(swipe.value);
    railController.setGestureLocked(swipe, swipe.value);
  }

  void _drawerVisibilityChanged() {
    final drawer = controller.quickSearchDrawerVisible;
    railController.setGestureLocked(drawer, drawer.value);
  }

  void _routeChanged() {
    targets.schedule();
    final root = _rootRouteChanges.value;
    final pane = root == null || root.settings.name == Routes.home ? adaptivePaneNavigation.compactTopRoute.value : null;
    final route = pane ?? root;
    if (route == null) {
      return;
    }
    if (route is PageRoute) {
      final reading = route.settings.name?.split('?').first == Routes.read;
      controller.setReaderRouteCurrent(reading);
      railController.readerActive = reading;
    }
    railController.didChangeTop(route, nested: pane != null);
  }

  void _drawerMoved() {
    final edge = controller.quickSearchDrawerEdge.value;
    final current = controller.value;
    if (current?.supportsSystemRail != true || current!.horizontalBars || !styleSetting.dashboardLiquidGlass.value) {
      railController.setDrawerPosition(null, null);
      return;
    }
    final geometry = controller.actionGeometry(current.size);
    final rail = geometry?.rightRail;
    railController.setDrawerPosition(edge, rail == null ? null : geometry!.rightRailCenter(rail));
  }

  @override
  void didChangeMetrics() {
    controller.refresh();
    targets.schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() => foreground = state == AppLifecycleState.resumed);
    if (foreground) {
      controller.refresh();
      targets.schedule();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _rootRouteChanges.removeListener(_routeChanged);
    adaptivePaneNavigation.compactTopRoute.removeListener(_routeChanged);
    NativeRailSwipeObserver.inProgress.removeListener(_swipeChanged);
    controller.quickSearchDrawerVisible.removeListener(_drawerVisibilityChanged);
    controller.quickSearchDrawerEdge.removeListener(_drawerMoved);
    railController.setDrawerPosition(null, null);
    railController.dispose();
    targets.dispose();
    if (widget.controller == null) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
      builder: (context, constraints) => NativeWindowGeometryScope(
            viewport: constraints.biggest,
            controller: controller,
            child: _ScrollTargetScope(
                targets: targets,
                child: Listener(
                  onPointerUp: (_) => targets.schedule(),
                  child: Stack(fit: StackFit.expand, children: [
                    AnimatedBuilder(
                      animation: controller,
                      child: NativeRailScope(controller: railController, child: widget.child),
                      builder: (context, child) {
                        final swipe = controller.swipeBackgroundGeometry(constraints.biggest);
                        final frozen = swipe ?? controller.drawerBackgroundGeometry(constraints.biggest);
                        final media = MediaQuery.of(context);
                        if (frozen == null) {
                          return MediaQuery(data: media, child: child!);
                        }
                        final viewPadding =
                            media.viewPadding.copyWith(top: frozen.safeArea.top, right: frozen.safeArea.right, bottom: swipe?.safeArea.bottom);
                        return MediaQuery(
                          data: media.copyWith(
                            viewPadding: viewPadding,
                            padding: media.padding.copyWith(
                              top: (viewPadding.top - media.viewInsets.top).clamp(0.0, viewPadding.top),
                              right: (viewPadding.right - media.viewInsets.right).clamp(0.0, viewPadding.right),
                              bottom: swipe == null
                                  ? media.padding.bottom
                                  : (viewPadding.bottom - media.viewInsets.bottom).clamp(0.0, viewPadding.bottom),
                            ),
                          ),
                          child: child!,
                        );
                      },
                    ),
                    Obx(() {
                      final glassEnabled = styleSetting.dashboardLiquidGlass.value;
                      return AnimatedBuilder(
                        animation: Listenable.merge([controller, targets, controller.quickSearchDrawerVisible]),
                        builder: (context, _) {
                          final geometry = glassEnabled
                              ? NativeWindowGeometryScope.actionGeometryOf(context)
                              : NativeWindowGeometryScope.liveGeometryOf(context);
                          final statusGeometry = controller.value?.forViewport(constraints.biggest);
                          final useSystemRail =
                              glassEnabled && statusGeometry?.supportsSystemRail == true && statusGeometry?.horizontalBars == false;
                          final rail = geometry?.rightRail;
                          final target = targets.active;
                          final drawerOpen = controller.quickSearchDrawerVisible.value;
                          void onPressed() {
                            if (!controller.quickSearchDrawerVisible.value && target?.available == true) {
                              target!.onPressed();
                            }
                            targets.schedule();
                          }

                          railController.enabled = useSystemRail;
                          railController.gestureRailCenter = rail == null ? null : geometry!.rightRailCenter(rail);
                          railController.dark = Theme.of(context).brightness == Brightness.dark;
                          railController.tint = Theme.of(context).colorScheme.primary.toARGB32();
                          final hasReturn = foreground && target?.available == true;
                          // Packet publication can follow a section selection in
                          // the same frame. Recheck the owning page at that point.
                          railController.returnAvailable = () => foreground && target?.available == true;
                          railController.returnLabel = hasReturn ? nativeReturnTitle(context) : null;
                          railController.onReturn = hasReturn ? onPressed : null;
                          railController.schedule();
                          if (useSystemRail || rail == null || !hasReturn || drawerOpen) {
                            return const SizedBox.shrink();
                          }
                          final side = geometry!.railScrollButtonSize(rail);
                          final rect = geometry.railActionRect(Size.square(side), bottomInset: MediaQuery.viewInsetsOf(context).bottom);
                          if (rect == null) {
                            return const SizedBox.shrink();
                          }
                          return Positioned.fromRect(
                            rect: rect,
                            child: FloatingActionButton(
                                key: const ValueKey('native-rail-scroll-to-top'),
                                heroTag: null,
                                onPressed: onPressed,
                                child: const Icon(Icons.arrow_upward)),
                          );
                        },
                      );
                    }),
                  ]),
                )),
          ));
}

String nativeReturnTitle(BuildContext context) => switch (Localizations.localeOf(context).languageCode) {
      'zh' => '回到顶部',
      'ko' => '맨 위로 이동',
      'pt' => 'Voltar ao topo',
      'ru' => 'Вернуться наверх',
      _ => 'Back to top',
    };

/// The page keeps its normal FAB when no native rail is present. For a rail it
/// publishes the same action to the window layer instead of offsetting a FAB
/// inside a possibly narrower Scaffold.
class NativeWindowScrollToTop extends StatefulWidget {
  final bool visible;
  final bool nativeRailOnly;
  final VoidCallback onPressed;
  final Widget child;
  const NativeWindowScrollToTop(
      {super.key, required this.visible, this.nativeRailOnly = false, required this.onPressed, required this.child});
  @override
  State<NativeWindowScrollToTop> createState() => _NativeWindowScrollToTopState();
}

class _NativeWindowScrollToTopState extends State<NativeWindowScrollToTop> {
  _ScrollTargets? targets;
  @override
  Widget build(BuildContext context) {
    ModalRoute.of(context); // Re-evaluate when this route is covered or restored.
    final selected = NativeRailSectionVisibility.isSelected(context);
    final next = context.dependOnInheritedWidgetOfExactType<_ScrollTargetScope>()?.targets;
    if (targets != next) {
      targets?.entries.remove(this);
      targets?.schedule();
      targets = next;
    }
    return Obx(() {
      final glass = styleSetting.dashboardLiquidGlass.value;
      final geometry = glass ? NativeWindowGeometryScope.actionGeometryOf(context) : NativeWindowGeometryScope.liveGeometryOf(context);
      final systemRail = glass && NativeWindowGeometryScope.geometryOf(context)?.supportsSystemRail == true;
      if (next != null) {
        final entry = next.entries.putIfAbsent(this, () => _ScrollTarget(this, widget.visible, widget.onPressed));
        entry.visible = widget.visible && selected && (!widget.nativeRailOnly || systemRail);
        entry.onPressed = widget.onPressed;
        next.schedule();
      }
      return !selected || (next != null && (geometry?.rightRail != null || systemRail)) ? const SizedBox.shrink() : widget.child;
    });
  }

  @override
  void dispose() {
    targets?.entries.remove(this);
    targets?.schedule();
    super.dispose();
  }
}
