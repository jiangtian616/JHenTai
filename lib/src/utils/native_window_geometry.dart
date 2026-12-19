import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// All rectangles arrive in the Flutter UIView's coordinate space, in points.
class NativeWindowGeometry {
  final Size size;
  final Rect statusBar;
  final EdgeInsets safeArea;
  final bool horizontalBars;
  final bool statusBarHidden;
  final bool supportsLiquidGlass;
  final bool supportsSystemRail;
  /// Explicit native model match; viewport width alone cannot identify Duo.
  final bool isDuoDevice;

  const NativeWindowGeometry(
      {required this.size,
      required this.statusBar,
      required this.safeArea,
      required this.horizontalBars,
      this.statusBarHidden = false,
      this.supportsLiquidGlass = false,
      this.supportsSystemRail = false,
      this.isDuoDevice = false});

  factory NativeWindowGeometry.fromMap(Map<dynamic, dynamic> data) {
    double number(Map<dynamic, dynamic> map, String key) =>
        (map[key] as num?)?.toDouble() ?? 0;
    final status = data['statusBar'] as Map<dynamic, dynamic>? ?? {};
    final safe = data['safeArea'] as Map<dynamic, dynamic>? ?? {};
    return NativeWindowGeometry(
      size: Size(number(data, 'width'), number(data, 'height')),
      statusBar: Rect.fromLTWH(number(status, 'x'), number(status, 'y'),
          number(status, 'width'), number(status, 'height')),
      safeArea: EdgeInsets.fromLTRB(number(safe, 'left'), number(safe, 'top'),
          number(safe, 'right'), number(safe, 'bottom')),
      horizontalBars: data['horizontalBars'] == true,
      statusBarHidden: data['statusBarHidden'] == true,
      supportsLiquidGlass: data['supportsLiquidGlass'] == true,
      supportsSystemRail: data['supportsSystemRail'] == true,
      isDuoDevice: data['isDuoDevice'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is NativeWindowGeometry &&
      other.size == size &&
      other.statusBar == statusBar &&
      other.safeArea == safeArea &&
      other.horizontalBars == horizontalBars &&
      other.statusBarHidden == statusBarHidden &&
      other.supportsLiquidGlass == supportsLiquidGlass &&
      other.supportsSystemRail == supportsSystemRail &&
      other.isDuoDevice == isDuoDevice;

  @override
  int get hashCode => Object.hash(size, statusBar, safeArea, horizontalBars, statusBarHidden, supportsLiquidGlass, supportsSystemRail, isDuoDevice);

  /// Reject the old display's packet while native and Flutter are resizing.
  NativeWindowGeometry? forViewport(Size viewport) {
    if (size.isEmpty ||
        viewport.isEmpty ||
        (size.aspectRatio - viewport.aspectRatio).abs() > .03) {
      return null;
    }
    final x = viewport.width / size.width, y = viewport.height / size.height;
    return NativeWindowGeometry(
        size: viewport,
        horizontalBars: horizontalBars,
        statusBarHidden: statusBarHidden,
        supportsLiquidGlass: supportsLiquidGlass,
        supportsSystemRail: supportsSystemRail,
        isDuoDevice: isDuoDevice,
        statusBar: Rect.fromLTRB(statusBar.left * x, statusBar.top * y,
            statusBar.right * x, statusBar.bottom * y),
        safeArea: EdgeInsets.fromLTRB(safeArea.left * x, safeArea.top * y,
            safeArea.right * x, safeArea.bottom * y));
  }

  bool get hasInlineHeader =>
      horizontalBars &&
      !statusBarHidden &&
      !statusBar.isEmpty &&
      statusBar.height < size.height / 3 &&
      size.shortestSide >= 600;

  double get headerHeight =>
      math.max(56, math.max(safeArea.top, statusBar.bottom));

  /// Moving the AppBar down by this padding and reducing its toolbar by the
  /// same amount shifts the controls' center by half the padding. The native
  /// status frame's origin matters; centering in the whole band loses it.
  /// UIKit's public frame describes the status region, not glyph ink bounds.
  /// A twelve-point optical correction handles the remaining observed difference.
  /// Preserve at least 48 logical pixels for interactive toolbar controls.
  double get headerTopInset => (2 * (statusBar.center.dy + 12) - headerHeight)
      .clamp(0.0, math.max(0.0, headerHeight - 48))
      .toDouble();

  /// Public UIKit APIs may describe a full-width status band, not individual
  /// icons. In that case reserve a conservative trailing group, not the band.
  double get headerTrailingWidth => statusBar.width < size.width / 2
      ? math.max(0, size.width - statusBar.left + 12)
      : math.min(size.width * .4, math.max(176, headerHeight * 2.5));

  Rect? get rightRail {
    if (horizontalBars || statusBarHidden || statusBar.isEmpty) {
      return null;
    }
    // Use native geometry, never a child Scaffold's already-consumed padding.
    final verticalStatus = statusBar.height > statusBar.width &&
        statusBar.center.dx > size.width / 2;
    // Some OS builds report the whole top band even with a side status group.
    // A wide asymmetric native right inset still identifies that rail; ordinary
    // landscape camera insets are symmetric and stay protected.
    final asymmetricRail = safeArea.right >= 44 &&
        safeArea.right > safeArea.left + 16 &&
        safeArea.top < 44;
    if (!verticalStatus && !asymmetricRail) {
      return null;
    }
    final width = verticalStatus
        ? math.max(safeArea.right, size.width - statusBar.left)
        : safeArea.right;
    if (width < 44 || width > size.width / 3) {
      return null;
    }
    return Rect.fromLTWH(size.width - width, 0, width, size.height);
  }

  /// Distance from the screen edge to the content boundary on the cover.
  double get railContentInset {
    final rail = rightRail;
    return rail == null ? 0 : rail.width + (isDuoDevice ? 8 : 0);
  }

  /// Inset for content next to the rendered 48-point vertical glass controls.
  /// The system's status-bar safe area also includes space outside the controls.
  double get glassRailContentInset {
    final rail = rightRail;
    if (rail == null || !supportsSystemRail) return railContentInset;
    return size.width - rightRailCenter(rail) + 24 + 12;
  }

  // The Duo cover uses a 10-point top inset with its vertical system bars.
  double get pageTopInset => isDuoDevice && rightRail != null ? 10 : safeArea.top;

  double rightRailCenter(Rect rail) {
    // On Duo's cover the reported inset is wider than the visual status group.
    // Calibrated against the clock and connectivity glyphs in Device Hub.
    final measuredCenter = statusBar.height > statusBar.width && statusBar.center.dx > size.width / 2
        ? statusBar.center.dx
        : rail.center.dx - (isDuoDevice ? 6 : 0);
    final half = railScrollButtonSize(rail) / 2;
    return measuredCenter.clamp(rail.left + half, rail.right - half).toDouble();
  }

  double railScrollButtonSize(Rect rail) => (rail.width - 8).clamp(44.0, 56.0).toDouble();

  /// Start the system fade as the drawer approaches the visible icon group.
  /// The fallback uses the same calibrated center as the app's rail.
  double? drawerStatusFadeBoundary({required bool alreadyHidden}) {
    final rail = rightRail;
    if (rail == null) {
      return null;
    }
    final vertical = statusBar.height > statusBar.width && statusBar.center.dx > size.width / 2;
    final iconRight = vertical ? statusBar.right : rightRailCenter(rail) + 22;
    return math.min(size.width, iconRight + (alreadyHidden ? 10 : 4));
  }

  /// One rail placement policy for ordinary page actions and window-level
  /// scroll-to-top. Keyboard, bottom bars and snackbars may increase clearance.
  Rect? railActionRect(Size buttonSize, {double bottomInset = 0, double? availableHeight}) {
    final rail = rightRail;
    if (rail == null || buttonSize.isEmpty || buttonSize.width > rail.width) {
      return null;
    }
    final height = math.min(size.height, availableHeight ?? size.height);
    final top = height - math.max(safeArea.bottom, bottomInset) - 16 - buttonSize.height;
    if (top < statusBar.bottom + 12) {
      return null;
    }
    final left = (rightRailCenter(rail) - buttonSize.width / 2).clamp(rail.left, rail.right - buttonSize.width).toDouble();
    return Rect.fromLTWH(left, top, buttonSize.width, buttonSize.height);
  }

}

class NativeWindowGeometryController
    extends ValueNotifier<NativeWindowGeometry?> {
  static const channel = MethodChannel('top.jtmonster.jhentai/window_geometry');
  final ValueChanged<Map<dynamic, dynamic>>? onDiagnostic;
  bool _started = false;
  bool _refreshing = false;
  bool _refreshAgain = false;
  final Map<Object, bool> _readers = {};
  final Set<Object> _quickSearchDrawers = {};
  final Map<Object, double> _drawerEdges = {};
  final quickSearchDrawerVisible = ValueNotifier<bool>(false);
  final quickSearchDrawerEdge = ValueNotifier<double?>(null);
  bool _drawerHidesStatus = false;
  NativeWindowGeometry? _lastVisibleSideRail;
  NativeWindowGeometry? _drawerBackgroundGeometry;
  NativeWindowGeometry? _swipeBackgroundGeometry;
  bool _preserveQuickSearchRail = false;
  NativeWindowGeometry? _lastVisibleInner;
  bool _readerRouteCurrent = true;
  bool get _readerActive => _readerRouteCurrent && _readers.isNotEmpty;
  bool get _readerImmersive => _readerActive && _readers.values.any((immersive) => immersive);

  void setReaderRouteCurrent(bool current) {
    final wasActive = _readerActive;
    _readerRouteCurrent = current;
    if (wasActive != _readerActive) {
      _syncReaderMode();
    }
  }

  /// A transient status change must not resize pages behind a reader or drawer.
  NativeWindowGeometry? pageGeometry(Size viewport) {
    final frozen = swipeBackgroundGeometry(viewport);
    if (frozen != null) return frozen;
    final current = value?.forViewport(viewport);
    if (current?.isDuoDevice == true && current!.statusBarHidden) {
      final visible = current.horizontalBars ? _lastVisibleInner : _lastVisibleSideRail;
      return visible?.forViewport(viewport) ?? current;
    }
    return drawerBackgroundGeometry(viewport) ?? current;
  }

  void setPageSwipeInProgress(bool active) {
    final current = value;
    if (active && current?.isDuoDevice != true) return;
    final next = active ? pageGeometry(current!.size) : null;
    if (identical(next, _swipeBackgroundGeometry)) return;
    _swipeBackgroundGeometry = next;
    notifyListeners();
  }

  NativeWindowGeometry? swipeBackgroundGeometry(Size viewport) {
    final frozen = _swipeBackgroundGeometry;
    if (frozen == null || frozen.size != value?.size || frozen.horizontalBars != value?.horizontalBars) return null;
    return frozen.forViewport(viewport);
  }
  bool _supportsReaderEdgeChrome = false;
  bool get supportsReaderEdgeChrome => _supportsReaderEdgeChrome;

  void setQuickSearchDrawerVisible(Object owner, bool visible) {
    if (_disposed) {
      return;
    }
    if (visible) {
      _quickSearchDrawers.add(owner);
    } else {
      _quickSearchDrawers.remove(owner);
      _drawerEdges.remove(owner);
    }
    final next = _quickSearchDrawers.isNotEmpty;
    if (quickSearchDrawerVisible.value != next) {
      if (next) {
        _preserveQuickSearchRail = true;
        final current = value;
        if (current?.isDuoDevice == true && current?.horizontalBars == false) {
          _drawerBackgroundGeometry = current?.statusBarHidden == true ? _lastVisibleSideRail : current;
        }
      } else if (value?.statusBarHidden != true) {
        _preserveQuickSearchRail = false;
        _drawerBackgroundGeometry = null;
      }
      quickSearchDrawerVisible.value = next;
      notifyListeners();
    }
    _updateDrawerCoverage();
  }

  void reportQuickSearchDrawerEdge(Object owner, double edge) {
    if (_disposed || !_quickSearchDrawers.contains(owner) || !edge.isFinite) {
      return;
    }
    final pixel = (edge * 2).round() / 2;
    if (_drawerEdges[owner] != pixel) {
      _drawerEdges[owner] = pixel;
      _updateDrawerCoverage();
    }
  }

  void _updateDrawerCoverage() {
    final edge = _drawerEdges.values.isEmpty ? null : _drawerEdges.values.reduce(math.min);
    quickSearchDrawerEdge.value = edge;
    final geometry = value;
    final source = geometry?.statusBarHidden == true ? _lastVisibleSideRail : geometry;
    final boundary = source?.drawerStatusFadeBoundary(alreadyHidden: _drawerHidesStatus);
    final hide = geometry?.horizontalBars == false && edge != null && boundary != null && edge <= boundary;
    if (hide != _drawerHidesStatus) {
      _drawerHidesStatus = hide;
      _syncQuickSearchDrawer(hide);
    }
  }

  /// Use the underlying page's insets throughout the drawer and status fade.
  NativeWindowGeometry? drawerBackgroundGeometry(Size viewport) {
    final current = value?.forViewport(viewport);
    final frozen = _drawerBackgroundGeometry;
    if (current == null || current.horizontalBars || current.statusBarHidden && _readerImmersive ||
        frozen == null || frozen.size != value?.size) {
      return null;
    }
    return frozen.forViewport(viewport);
  }

  /// Hiding the system icons for this drawer must not remove the app's rail.
  NativeWindowGeometry? actionGeometry(Size viewport) {
    final frozen = swipeBackgroundGeometry(viewport);
    if (frozen != null) return frozen;
    final current = value?.forViewport(viewport);
    if (current == null || current.horizontalBars || !current.statusBarHidden || !_preserveQuickSearchRail) {
      return current;
    }
    return _lastVisibleSideRail?.forViewport(viewport) ?? current;
  }

  Future<void> _syncQuickSearchDrawer(bool visible) async {
    if (!_started) {
      return;
    }
    try {
      await channel.invokeMethod<void>('setQuickSearchDrawerVisible', visible);
    } on MissingPluginException {
      // Hosts without the native window bridge keep their system status bar.
    } on PlatformException {
      // The native scene may already be shutting down.
    }
  }

  void retainReader(Object owner, {required bool immersive}) {
    final wasActive = _readerActive;
    final wasImmersive = _readerImmersive;
    _readers[owner] = immersive;
    if (wasActive != _readerActive || wasImmersive != _readerImmersive) {
      _syncReaderMode();
    }
  }

  void releaseReader(Object owner) {
    final wasActive = _readerActive;
    final wasImmersive = _readerImmersive;
    _readers.remove(owner);
    if (wasActive != _readerActive || wasImmersive != _readerImmersive) {
      _syncReaderMode();
    }
  }

  Future<void> _syncReaderMode() async {
    if (!_started || _disposed) {
      return;
    }
    try {
      await channel.invokeMethod<void>('setReaderState',
          {'active': _readerActive, 'immersive': _readerImmersive});
    } on MissingPluginException {
      // Older/non-iOS hosts retain their normal status bar configuration.
    } on PlatformException {
      // A disappearing scene may no longer accept window configuration.
    }
  }

  bool _disposed = false;
  NativeWindowGeometryController({this.onDiagnostic}) : super(null);

  void start() {
    if (_started || kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    _started = true;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'geometryChanged' && call.arguments is Map) {
        accept(call.arguments as Map);
      }
    });
    refresh();
    if (_drawerHidesStatus) {
      _syncQuickSearchDrawer(true);
    }
    if (_readers.isNotEmpty) {
      _syncReaderMode();
    }
  }

  void accept(Map<dynamic, dynamic> data) {
    if (_disposed) {
      return;
    }
    final next = NativeWindowGeometry.fromMap(data);
    if (next.size.isEmpty) {
      return;
    }
    if (next.rightRail != null) {
      _lastVisibleSideRail = next;
    }
    if (next.hasInlineHeader && next.isDuoDevice) {
      _lastVisibleInner = next;
    }
    if (!quickSearchDrawerVisible.value && (!next.statusBarHidden || data['readerImmersive'] == true)) {
      _preserveQuickSearchRail = false;
      _drawerBackgroundGeometry = null;
    }
    if (next.horizontalBars || next.size != _drawerBackgroundGeometry?.size) {
      _drawerBackgroundGeometry = null;
    }
    _supportsReaderEdgeChrome = _supportsReaderEdgeChrome ||
        next.rightRail != null ||
        next.size.shortestSide >= 600;
    final changed = value != next;
    value = next;
    _updateDrawerCoverage();
    if (changed) {
      onDiagnostic?.call(data);
    }
  }

  Future<void> refresh() async {
    if (!_started || _disposed) {
      return;
    }
    if (_refreshing) {
      _refreshAgain = true;
      return;
    }
    _refreshing = true;
    try {
      do {
        _refreshAgain = false;
        final packet = await channel.invokeMapMethod<dynamic, dynamic>('getGeometry');
        if (packet != null && !_refreshAgain) {
          accept(packet);
        }
      } while (_refreshAgain && !_disposed);
    } on MissingPluginException {
      // Older builds and non-iOS test hosts retain normal Flutter placement.
    } on PlatformException {
      // During scene restoration the first layout notification retries this.
    } finally {
      _refreshing = false;
    }
  }

  @override
  void dispose() {
    if (_readers.isNotEmpty) {
      _readers.clear();
      _syncReaderMode();
    }
    if (_drawerHidesStatus) {
      _syncQuickSearchDrawer(false);
    }
    quickSearchDrawerVisible.dispose();
    quickSearchDrawerEdge.dispose();
    _disposed = true;
    if (_started) {
      channel.setMethodCallHandler(null);
    }
    super.dispose();
  }
}

class NativeWindowGeometryScope
    extends InheritedNotifier<NativeWindowGeometryController> {
  final Size viewport;
  const NativeWindowGeometryScope(
      {super.key,
      required this.viewport,
      required NativeWindowGeometryController controller,
      required super.child})
      : super(notifier: controller);
  @override
  bool updateShouldNotify(covariant NativeWindowGeometryScope oldWidget) =>
      viewport != oldWidget.viewport || super.updateShouldNotify(oldWidget);

  static NativeWindowGeometryController? controllerOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<NativeWindowGeometryScope>()
          ?.notifier;

  static NativeWindowGeometry? geometryOf(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<NativeWindowGeometryScope>();
    if (scope == null) {
      return null;
    }
    return scope.notifier?.pageGeometry(scope.viewport);
  }

  static NativeWindowGeometry? liveGeometryOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<NativeWindowGeometryScope>();
    return scope?.notifier?.value?.forViewport(scope.viewport);
  }

  static NativeWindowGeometry? actionGeometryOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<NativeWindowGeometryScope>();
    return scope?.notifier?.actionGeometry(scope.viewport);
  }
}

/// Only the pane touching the window's trailing edge reserves status icons.
class NativeWindowPane extends InheritedWidget {
  final bool trailing;
  const NativeWindowPane(
      {super.key, required this.trailing, required super.child});
  static bool isTrailing(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<NativeWindowPane>()
          ?.trailing ??
      true;
  @override
  bool updateShouldNotify(NativeWindowPane oldWidget) =>
      oldWidget.trailing != trailing;
}
