import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../setting/style_setting.dart';
import '../utils/native_window_geometry.dart';

Map<String, Object>? nativeIcon(IconData? icon) => switch (icon?.fontFamily) {
      'MaterialIcons' || 'CupertinoIcons' => {'font': icon!.fontFamily!, 'codePoint': icon.codePoint, 'mirrors': icon.matchTextDirection},
      _ => null,
    };

class GlassRailButton {
  const GlassRailButton(this.id, this.symbol, this.label, this.onPressed,
      {this.icon, this.onLongPress, this.menu = const [], this.enabled = true, this.emphasized = false});

  final String id;
  final String symbol;
  final String label;
  final VoidCallback onPressed;
  final IconData? icon;
  final VoidCallback? onLongPress;
  final List<GlassRailMenuAction> menu;
  final bool enabled;
  final bool emphasized;
}

class GlassRailMenuAction {
  const GlassRailMenuAction(this.id, this.label, this.symbol, this.onPressed,
      {this.icon, this.destructive = false, this.enabled = true, this.selected = false});
  final String id;
  final String label;
  final String symbol;
  final VoidCallback onPressed;
  final IconData? icon;
  final bool destructive;
  final bool enabled;
  final bool selected;
}

class NativeRailTabs {
  const NativeRailTabs({required this.labels, required this.selected, required this.onSelected});

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;

  static const _symbols = [('house.fill', Icons.home), ('arrow.down.circle.fill', Icons.download), ('gearshape.fill', Icons.settings)];

  List<Map<String, Object?>> get items => [
        for (var index = 0; index < _symbols.length; index++)
          {'label': labels[index], 'symbol': _symbols[index].$1, 'icon': nativeIcon(_symbols[index].$2)},
      ];
}

bool nativeRailPageIsVisible(State state) {
  if (!state.mounted) {
    return false;
  }
  var visible = true;
  state.context.visitAncestorElements((element) {
    final widget = element.widget;
    visible = !((widget is Offstage && widget.offstage) ||
        (widget is Visibility && !widget.visible) ||
        (widget is NativeRailSectionVisibility && !widget.selected));
    return visible;
  });
  if (!visible) {
    return false;
  }
  // A root dialog or reader can cover a nested navigator's current page.
  var context = state.context;
  NavigatorState? previous;
  while (true) {
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      return false;
    }
    final navigator = Navigator.maybeOf(context);
    if (navigator == null || navigator == previous) {
      return true;
    }
    previous = navigator;
    context = navigator.context;
  }
}

/// Both the root and the two adaptive navigators can own a back gesture.
class NativeRailSwipeObserver extends NavigatorObserver {
  static final inProgress = ValueNotifier<bool>(false);
  static final _owners = <NativeRailSwipeObserver>{};

  @override
  void didStartUserGesture(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _owners.add(this);
    inProgress.value = true;
  }

  @override
  void didStopUserGesture() {
    _owners.remove(this);
    inProgress.value = _owners.isNotEmpty;
  }

  void dispose() => didStopUserGesture();
}

class NativeRailController {
  NativeRailController() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'tap' && !covered) {
        if (_popupOpen) {
          if (call.arguments == 'back') {
            final popup = _popupRoute;
            if (popup != null && popup.isCurrent && popup.navigator != null) {
              popup.navigator!.maybePop();
            } else if (Get.key.currentState?.canPop() == true) {
              Get.key.currentState!.maybePop();
            }
          }
          return;
        }
        _actions[call.arguments]?.call();
      }
    });
  }

  static const _channel = MethodChannel('top.jtmonster.jhentai/system_rail');
  final _pages = <_NativeRailPageState>{};
  var _actions = <String, VoidCallback>{};
  String? _rendered;
  bool _pending = false;
  bool _disposed = false;
  Route<dynamic>? _topRoute;
  Route<dynamic>? _poppingRoute;
  PopupRoute<dynamic>? _popupRoute;
  final _routeIds = Expando<int>();
  int _nextRouteId = 0;
  Animation<double>? _topAnimation;
  bool _nestedTop = false;
  bool _popupOpen = false;

  void didChangeTop(Route<dynamic> route, {bool nested = false}) {
    if (route is PopupRoute) {
      _popupOpen = true;
      _popupRoute = route;
      return;
    }
    final wasPopupOpen = _popupOpen;
    _popupOpen = false;
    _popupRoute = null;
    if (_topRoute == route && _nestedTop == nested) {
      if (wasPopupOpen) schedule();
      return;
    }
    _topAnimation?.removeStatusListener(_topAnimationChanged);
    _topAnimation = route is TransitionRoute ? route.animation : null;
    _topAnimation?.addStatusListener(_topAnimationChanged);
    _topRoute = route;
    if (_poppingRoute != null && _poppingRoute != route) {
      _poppingRoute = null;
    }
    _nestedTop = nested;
    // The previous buttons can remain visible until the new route has laid
    // out its controls. Their callbacks belong to the outgoing route.
    _actions = {};
    schedule();
  }

  void _topAnimationChanged(AnimationStatus status) {
    // A route may have been offstage when its rail first registered for layout.
    if (status == AnimationStatus.completed || status == AnimationStatus.dismissed) {
      schedule();
    }
  }

  bool enabled = false;
  bool dark = false;
  int? tint;
  bool readerActive = false;
  double? _drawerEdge;
  double? _railCenter;
  double? gestureRailCenter;
  final _gestureOwners = <Object>{};
  bool _nativeGestureLocked = false;
  bool get covered => _drawerEdge != null || _gestureOwners.isNotEmpty || _nativeGestureLocked;

  int _routeId(Route<dynamic>? route) => route == null ? 0 : _routeIds[route] ??= ++_nextRouteId;

  void setGestureLocked(Object owner, bool locked) {
    if (locked) {
      _gestureOwners.add(owner);
      _syncGestureLock();
    } else if (_gestureOwners.remove(owner)) {
      // Publish the destination's controls before letting UIKit accept touches.
      schedule();
    }
  }

  void _syncGestureLock() {
    final locked = enabled && _gestureOwners.isNotEmpty;
    if (locked == _nativeGestureLocked) return;
    _nativeGestureLocked = locked;
    _send('setGestureLocked', {'locked': locked, 'center': gestureRailCenter});
  }

  void setDrawerPosition(double? edge, double? center) {
    if (_drawerEdge == edge && _railCenter == center) return;
    _drawerEdge = edge;
    _railCenter = center;
    _send('setDrawerPosition', {'edge': edge, 'center': center});
  }

  String? returnLabel;
  VoidCallback? onReturn;
  bool Function()? returnAvailable;
  String? _renderedReturnLabel;

  void schedule() {
    if (_pending || _disposed) {
      return;
    }
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (!_disposed) {
        if (_gestureOwners.isNotEmpty) _syncGestureLock();
        _update();
        _syncGestureLock();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _update() {
    // Flutter popups cover the current page without replacing its UIKit bars.
    if (_popupOpen) {
      return;
    }
    // Button visibility can change while the current page scrolls. Keep that
    // update out of the navigation and tab configuration.
    final showReturn = enabled && onReturn != null && (returnAvailable?.call() ?? true);
    final nextReturnLabel = showReturn ? returnLabel : null;
    if (nextReturnLabel != _renderedReturnLabel) {
      _renderedReturnLabel = nextReturnLabel;
      _send('setReturnAction', {
        'label': nextReturnLabel,
        if (nextReturnLabel != null) 'icon': nativeIcon(Icons.arrow_upward),
      });
    }
    final route = _topRoute;
    final registered = enabled
        ? _pages.where((page) => route == null || (_nestedTop ? page.pageRoute : page.rootRoute) == route).toList()
        : const <_NativeRailPageState>[];
    var active = registered.where(nativeRailPageIsVisible).toList();
    if (enabled && active.every((page) => page.widget.readinessOnly) && route?.isCurrent == true) {
      // The destination navigator can still be offstage while crossing panes.
      // Offstage sections within that navigator have their own selection state.
      active = registered.where((page) => page.sectionSelected).toList();
    }
    // The hosted download root registers its toolbar after the route itself.
    // Keep the previous appearance until those controls are available. Their
    // callbacks were already cleared in didChangeTop.
    if (enabled && route?.settings.name == '/download' &&
        active.every((page) => page.widget.readinessOnly)) {
      return;
    }
    final tabsPage = active.where((page) => page.widget.tabs != null).lastOrNull;
    final section = active.where((page) => page.widget.section != null).lastOrNull?.widget.section;
    final buttons = <String, GlassRailButton>{
      for (final page in active)
        for (final button in page.widget.buttons) button.id: button,
    };
    VoidCallback? temporaryBack;
    if (enabled && active.isEmpty && !_nestedTop && !readerActive && route is PageRoute &&
        !route.isFirst && route.navigator?.canPop() == true) {
      temporaryBack = () {
        if (_poppingRoute == route || route != _topRoute) return;
        _poppingRoute = route;
        route.navigator?.maybePop();
      };
      buttons['back'] = GlassRailButton('back', 'chevron.left', 'back'.tr, temporaryBack, icon: Icons.arrow_back_ios_new);
    }
    final tabs = tabsPage?.widget.tabs;
    _actions = {
      for (final page in active) ..._buttonActions(page.widget.buttons, route: route, isCurrent: () => nativeRailPageIsVisible(page)),
      if (tabs != null)
        for (var index = 0; index < tabs.labels.length; index++)
          'tab:$index': () {
            if (nativeRailPageIsVisible(tabsPage!)) {
              tabs.onSelected(index);
            }
          },
      if (showReturn && onReturn != null) 'return': onReturn!,
      if (temporaryBack != null) 'back': temporaryBack,
    };
    _publish(buttons.values, tabs: tabs, section: section);
  }

  Map<String, VoidCallback> _buttonActions(List<GlassRailButton> buttons, {required Route<dynamic>? route, required bool Function() isCurrent}) {
    VoidCallback guardAction(String id, VoidCallback action) => () {
          if (!isCurrent()) return;
          if (id == 'back') {
            if (route != null && (_poppingRoute == route || route != _topRoute)) return;
            _poppingRoute = route;
          }
          action();
        };

    return {
      for (final button in buttons.where((button) => button.enabled)) ...{
        button.id: guardAction(button.id, button.onPressed),
        if (button.onLongPress != null) '${button.id}:longPress': guardAction('${button.id}:longPress', button.onLongPress!),
        for (final item in button.menu.where((item) => item.enabled))
          '${button.id}:menu:${item.id}': guardAction('${button.id}:menu:${item.id}', item.onPressed),
      },
    };
  }

  void _publish(Iterable<GlassRailButton> buttons, {NativeRailTabs? tabs, String? section}) {
    final packet = {
      'route': _routeId(_topRoute),
      if (section != null) 'section': section,
      'buttons': [
        for (final button in buttons)
          {
            'id': button.id,
            'symbol': button.symbol,
            if (button.icon != null) 'icon': nativeIcon(button.icon),
            'label': button.label,
            'enabled': button.enabled,
            if (button.emphasized) 'emphasized': true,
            if (button.onLongPress != null) 'longPressTitle': 'home'.tr,
            'menu': [
              for (final item in button.menu)
                {
                  'id': item.id,
                  'title': item.label,
                  'symbol': item.symbol,
                  'icon': nativeIcon(item.icon),
                  'destructive': item.destructive,
                  'enabled': item.enabled,
                  'selected': item.selected,
                },
            ],
          },
      ],
      'tabs': tabs?.items ?? const [],
      'selected': tabs?.selected ?? 0,
      'dark': enabled ? dark : null,
      if (enabled && tint != null) 'tint': tint,
      'center': enabled ? gestureRailCenter : null,
      'readerActive': enabled && readerActive,
    };
    final encoded = jsonEncode(packet);
    if (encoded != _rendered && (enabled || _rendered != null)) {
      _rendered = encoded;
      _send('configure', packet);
    }
  }

  Future<void> _send(String method, Map<String, Object?> packet) async {
    try {
      await _channel.invokeMethod<void>(method, packet);
    } on MissingPluginException {
      // Non-Duo and older iOS hosts retain their Flutter navigation.
    }
  }

  void dispose() {
    _disposed = true;
    _gestureOwners.clear();
    _syncGestureLock();
    _topAnimation?.removeStatusListener(_topAnimationChanged);
    _channel.setMethodCallHandler(null);
  }
}

/// A Scaffold only mounts the drawer contents while the drawer is in use.
class NativeRailDrawerLock extends StatefulWidget {
  const NativeRailDrawerLock({super.key, required this.child});

  final Widget child;

  @override
  State<NativeRailDrawerLock> createState() => _NativeRailDrawerLockState();
}

class _NativeRailDrawerLockState extends State<NativeRailDrawerLock> {
  NativeRailController? _rail;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = TickerMode.valuesOf(context).enabled ? NativeRailScope.of(context) : null;
    if (_rail == next) return;
    _rail?.setGestureLocked(this, false);
    _rail = next;
    _rail?.setGestureLocked(this, true);
  }

  @override
  void dispose() {
    _rail?.setGestureLocked(this, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class NativeRailScope extends InheritedWidget {
  const NativeRailScope({super.key, required this.controller, required super.child});
  final NativeRailController controller;

  static NativeRailController? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<NativeRailScope>()?.controller;

  @override
  bool updateShouldNotify(NativeRailScope oldWidget) => controller != oldWidget.controller;
}

/// Registers the active page's controls with the window's UIKit bars.
/// The page keeps its standard Flutter bar when it is narrower than the window.
class NativeGlassRail extends StatelessWidget {
  const NativeGlassRail(
      {super.key, this.buttons = const [], this.tabs, this.section, this.keepPlacementWhenEmpty = false, required this.builder});

  final List<GlassRailButton> buttons;
  final NativeRailTabs? tabs;
  final String? section;
  final bool keepPlacementWhenEmpty;
  final Widget Function(BuildContext context, bool useRail) builder;

  @override
  Widget build(BuildContext context) => Obx(() {
        final enabled = styleSetting.dashboardLiquidGlass.value;
        final geometry = enabled ? NativeWindowGeometryScope.geometryOf(context) : null;
        return LayoutBuilder(builder: (context, constraints) {
          final useRail = geometry?.supportsSystemRail == true &&
              !geometry!.horizontalBars &&
              (geometry.size.width - constraints.maxWidth).abs() < 1 &&
              (keepPlacementWhenEmpty || buttons.isNotEmpty || tabs != null || section != null);
          return _NativeRailPage(
            buttons: useRail ? buttons : const [],
            tabs: useRail ? tabs : null,
            section: useRail ? section : null,
            child: builder(context, useRail),
          );
        });
      });
}

/// Registers the route even when it has no toolbar. A route with no controls
/// can then publish an empty rail as soon as its first frame is ready.
class NativeRailRouteContent extends StatelessWidget {
  const NativeRailRouteContent({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => _NativeRailPage(buttons: const [], readinessOnly: true, child: child);
}

/// Distinguishes a hidden section from a route being prepared offstage by the navigator.
class NativeRailSectionVisibility extends InheritedWidget {
  const NativeRailSectionVisibility({super.key, required this.selected, required super.child});
  final bool selected;

  static bool isSelected(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NativeRailSectionVisibility>()?.selected ?? true;

  @override
  bool updateShouldNotify(NativeRailSectionVisibility oldWidget) => selected != oldWidget.selected;
}

class _NativeRailPage extends StatefulWidget {
  const _NativeRailPage({required this.buttons, this.tabs, this.section, this.readinessOnly = false, required this.child});
  final List<GlassRailButton> buttons;
  final NativeRailTabs? tabs;
  final String? section;
  final bool readinessOnly;
  final Widget child;

  @override
  State<_NativeRailPage> createState() => _NativeRailPageState();
}

/// Registers a control built inside a reactive toolbar branch.
class NativeRailButtonSlot extends StatelessWidget {
  const NativeRailButtonSlot({super.key, required this.button, required this.child});
  final GlassRailButton button;
  final Widget child;

  @override
  Widget build(BuildContext context) => _NativeRailPage(buttons: [button], child: child);
}

class _NativeRailPageState extends State<_NativeRailPage> {
  NativeRailController? _controller;
  Route<dynamic>? rootRoute;
  Route<dynamic>? pageRoute;
  bool sectionSelected = true;

  @override
  Widget build(BuildContext context) {
    sectionSelected = NativeRailSectionVisibility.isSelected(context);
    pageRoute = rootRoute = ModalRoute.of(context);
    var ancestor = Navigator.maybeOf(context);
    while (ancestor != null) {
      rootRoute = ModalRoute.of(ancestor.context) ?? rootRoute;
      final parent = Navigator.maybeOf(ancestor.context);
      if (parent == ancestor) break;
      ancestor = parent;
    }
    final controller = NativeRailScope.of(context);
    if (controller != _controller) {
      _controller?._pages.remove(this);
      _controller?.schedule();
      _controller = controller;
      controller?._pages.add(this);
    }
    controller?.schedule();
    return widget.child;
  }

  @override
  void dispose() {
    _controller?._pages.remove(this);
    _controller?.schedule();
    super.dispose();
  }
}
