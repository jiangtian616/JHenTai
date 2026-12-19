import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import '../setting/style_setting.dart';
import '../utils/native_window_geometry.dart';
import 'adaptive_split_view.dart';
import 'native_glass_rail.dart';
import 'native_section_header.dart';

/// Opt app-bar pages into the native horizontal status band without changing
/// unrelated pages, dialogs or readers. Content consumes outer right clearance
/// once, so pages without their own SafeArea cannot enter the native status rail.
class NativeWindowScaffold extends StatelessWidget {
  /// Device-specific optical calibration confirmed on iPhone Duo.
  static const double _duoInnerHeaderDownshift = 7;

  final GlobalKey<ScaffoldState>? scaffoldKey;
  final Color? backgroundColor;
  final PreferredSizeWidget? appBar;
  final Widget? body;

  /// Embedded drawers keep their local header instead of sharing the window band.
  final bool adaptHeader;

  /// Full-width galleries apply the rail inset to individual sections.
  final bool avoidBodyRight;
  /// Scrollable pages reserve the header with [NativeHeaderInset].
  final bool scrollsUnderHeader;
  final Widget? floatingActionButton;
  final GlassRailButton? railFloatingAction;
  final FloatingActionButtonLocation? floatingActionButtonLocation;
  final Widget? endDrawer;
  final double? drawerEdgeDragWidth;
  final bool endDrawerEnableOpenDragGesture;
  final bool? resizeToAvoidBottomInset;
  final Widget? bottomNavigationBar;

  const NativeWindowScaffold(
      {super.key,
      this.scaffoldKey,
      this.backgroundColor,
      this.appBar,
      this.body,
      this.adaptHeader = true,
      this.avoidBodyRight = true,
      this.scrollsUnderHeader = true,
      this.floatingActionButton,
      this.railFloatingAction,
      this.floatingActionButtonLocation,
      this.endDrawer,
      this.drawerEdgeDragWidth,
      this.endDrawerEnableOpenDragGesture = true,
      this.resizeToAvoidBottomInset,
      this.bottomNavigationBar});

  @override
  Widget build(BuildContext context) {
    final bar = appBar;
    final route = ModalRoute.of(context);
    if (!adaptHeader || bar is! AppBar) return _buildScaffold(context, bar);
    final hasBack = bar.leading is BackButton ||
        bar.leading == null &&
            bar.automaticallyImplyLeading &&
            route is PageRoute &&
            route.impliesAppBarDismissal &&
            !route.fullscreenDialog;
    final leading = hasBack
        ? GlassRailButton('back', 'chevron.left', MaterialLocalizations.of(context).backButtonTooltip,
            (bar.leading as BackButton?)?.onPressed ?? () => Navigator.maybePop(context),
            icon: Icons.arrow_back_ios_new)
        : _railAction(context, 'headerLeading', bar.leading);
    final actions = bar.actions ?? const <Widget>[];
    final migrated = [for (final (index, action) in actions.indexed) _railAction(context, 'headerAction$index', action)];
    final buttons = [
      if (leading != null) leading,
      ...migrated.whereType<GlassRailButton>(),
      if (railFloatingAction != null) railFloatingAction!,
    ];
    if (buttons.isEmpty && actions.isEmpty && bar.title is! NativeToolbarControl) return _buildScaffold(context, bar);
    return NativeGlassRail(
      buttons: buttons,
      keepPlacementWhenEmpty: true,
      builder: (context, useRail) => _NativeToolbarPlacement(
        useRail: useRail,
        child: _buildScaffold(
            context,
            useRail
                ? _withRemainingToolbar(bar, leading == null, [
                    for (final (index, action) in actions.indexed)
                      if (migrated[index] == null) action
                  ])
                : bar,
            hideFloatingAction: useRail && railFloatingAction != null),
      ),
    );
  }

  Widget _buildScaffold(BuildContext context, PreferredSizeWidget? appBar, {bool hideFloatingAction = false}) {
    final geometry = NativeWindowGeometryScope.geometryOf(context);
    final supportsSoft = !kIsWeb && Theme.of(context).platform == TargetPlatform.iOS && geometry?.supportsLiquidGlass == true;
    final supportsGlass = supportsSoft && geometry?.isDuoDevice == true;
    return Obx(() {
      final glassEnabled = styleSetting.dashboardLiquidGlass.value;
      final glass = glassEnabled && supportsGlass && adaptHeader && appBar is AppBar;
      final soft = glassEnabled && supportsSoft && adaptHeader && scrollsUnderHeader && appBar is AppBar && body != null;
      return _buildLayout(context, appBar, geometry, glass: glass, soft: soft, hideFloatingAction: hideFloatingAction);
    });
  }

  Widget _buildLayout(BuildContext context, PreferredSizeWidget? appBar, NativeWindowGeometry? geometry,
      {required bool glass, required bool soft, required bool hideFloatingAction}) {
    return AdaptivePaneRouteVisibility(child: LayoutBuilder(builder: (context, constraints) {
      final trailing = NativeWindowPane.isTrailing(context);
      final reserve = geometry != null && trailing ? geometry.headerTrailingWidth : 0.0;
      final center = glass && appBar is AppBar ? NativeSectionHeader.centerOf(context) : null;
      final inline = adaptHeader && geometry?.hasInlineHeader == true && appBar is AppBar && constraints.maxWidth >= reserve + 144;
      final downshift = geometry?.isDuoDevice == true ? _duoInnerHeaderDownshift : 0.0;
      final media = MediaQuery.of(context);
      final railInset = trailing && glass ? geometry?.glassRailContentInset ?? 0.0 : 0.0;
      final nativeRight = trailing ? math.max(geometry?.safeArea.right ?? 0.0, geometry?.railContentInset ?? 0.0) : 0.0;
      final rightInset = railInset > 0 ? railInset : math.max(media.padding.right, nativeRight);
      final topInset =
          adaptHeader && geometry?.isDuoDevice == true && geometry?.rightRail != null ? geometry!.pageTopInset : media.padding.top;
      final protectedMedia = media.copyWith(padding: media.padding.copyWith(right: rightInset, top: inline || center != null ? 0 : topInset));
      final menu = appBar is AppBar ? appBar.leading : null;
      final glassBar = glass || soft
          ? _withRemainingToolbar(
              appBar as AppBar,
              true,
              appBar.actions ?? const [],
              transparent: true,
              leading: glass && menu is IconButton && _toolbarIcon(menu.icon) == Icons.menu && menu.onPressed != null
                  ? _NativeGlassMenuButton(
                      fallback: menu,
                      label: menu.tooltip ?? MaterialLocalizations.of(context).openAppDrawerTooltip,
                      onPressed: menu.onPressed!,
                    )
                  : null,
            )
          : appBar;
      PreferredSizeWidget? bar = glassBar;
      if ((center != null || inline) && appBar is AppBar) {
        final height = center != null ? NativeSectionHeader.height(center) : geometry!.headerHeight + downshift;
        final start = center != null ? NativeSectionHeader.top(center) : geometry!.headerTopInset + downshift;
        final theme = Theme.of(context);
        bar = PreferredSize(
          preferredSize: Size.fromHeight(height + (appBar.bottom?.preferredSize.height ?? 0)),
          child: Padding(
            padding: EdgeInsets.only(top: start, right: math.max(0.0, reserve - rightInset)),
            child: Theme(
              data: theme.copyWith(appBarTheme: theme.appBarTheme.copyWith(toolbarHeight: height - start)),
              child: glassBar!,
            ),
          ),
        );
      }
      Widget buildScaffold(PreferredSizeWidget? header, ValueNotifier<int>? edgeLevel) {
        return MediaQuery(
          data: protectedMedia,
          child: Scaffold(
              key: scaffoldKey,
              backgroundColor: backgroundColor,
              appBar: header,
              extendBodyBehindAppBar: soft,
              body: scrollsUnderHeader && body != null
                  ? Builder(builder: (context) {
                      final bodyMedia = MediaQuery.of(context);
                      return _NativeHeaderInset(
                        top: soft ? bodyMedia.padding.top : 0,
                        scrollEdge: edgeLevel,
                        child: MediaQuery(
                          data: soft ? bodyMedia.removePadding(removeTop: true) : bodyMedia,
                          child: NotificationListener<ScrollMetricsNotification>(
                            onNotification: (note) {
                              if (edgeLevel != null) _updateTitleEdge(note.depth, note.metrics, edgeLevel);
                              return false;
                            },
                            child: NotificationListener<ScrollNotification>(
                              onNotification: (note) {
                                if (edgeLevel != null) _updateTitleEdge(note.depth, note.metrics, edgeLevel);
                                return false;
                              },
                              child: _buildBody(media)!,
                            ),
                          ),
                        ),
                      );
                    })
                  : _buildBody(media),
              floatingActionButton: hideFloatingAction ? null : floatingActionButton,
              floatingActionButtonLocation: floatingActionButtonLocation ??
                  (geometry != null && (constraints.maxHeight - geometry.size.height).abs() < 1
                      ? _NativeWindowFabLocation(geometry, allowRail: trailing && (constraints.maxWidth - geometry.size.width).abs() < 1)
                      : null),
              endDrawer: endDrawer,
              drawerEdgeDragWidth: drawerEdgeDragWidth,
              endDrawerEnableOpenDragGesture: endDrawerEnableOpenDragGesture,
              resizeToAvoidBottomInset: resizeToAvoidBottomInset,
              bottomNavigationBar: bottomNavigationBar),
        );
      }

      if (!scrollsUnderHeader || bar == null || body == null) return buildScaffold(bar, null);
      return _NativeTitleBackdrop(
        bar: bar,
        enabled: soft,
        bottomExtension: 24,
        builder: buildScaffold,
      );
    }));
  }

  // Match the original AppBar's theme and behavior when UIKit hosts Back.
  AppBar _withRemainingToolbar(AppBar bar, bool keepLeading, List<Widget> actions, {bool transparent = false, Widget? leading}) => AppBar(
        key: bar.key,
        leading: keepLeading ? leading ?? bar.leading : null,
        automaticallyImplyLeading: keepLeading && bar.automaticallyImplyLeading,
        title: bar.title,
        actions: actions,
        automaticallyImplyActions: bar.automaticallyImplyActions && bar.actions?.isNotEmpty != true,
        flexibleSpace: bar.flexibleSpace,
        bottom: bar.bottom,
        elevation: transparent ? 0 : bar.elevation,
        scrolledUnderElevation: transparent ? 0 : bar.scrolledUnderElevation,
        notificationPredicate: bar.notificationPredicate,
        shadowColor: bar.shadowColor,
        surfaceTintColor: bar.surfaceTintColor,
        shape: bar.shape,
        backgroundColor: transparent ? Colors.transparent : bar.backgroundColor,
        foregroundColor: bar.foregroundColor,
        iconTheme: bar.iconTheme,
        actionsIconTheme: bar.actionsIconTheme,
        primary: bar.primary,
        centerTitle: bar.centerTitle,
        excludeHeaderSemantics: bar.excludeHeaderSemantics,
        titleSpacing: bar.titleSpacing,
        toolbarOpacity: bar.toolbarOpacity,
        bottomOpacity: bar.bottomOpacity,
        toolbarHeight: bar.toolbarHeight,
        leadingWidth: bar.leadingWidth,
        toolbarTextStyle: bar.toolbarTextStyle,
        titleTextStyle: bar.titleTextStyle,
        systemOverlayStyle: bar.systemOverlayStyle,
        forceMaterialTransparency: transparent || bar.forceMaterialTransparency,
        useDefaultSemanticsOrder: bar.useDefaultSemanticsOrder,
        clipBehavior: bar.clipBehavior,
        actionsPadding: bar.actionsPadding,
        animateColor: bar.animateColor,
      );

  Widget? _buildBody(MediaQueryData originalMedia) {
    if (body == null) {
      return null;
    }
    if (avoidBodyRight) {
      return SafeArea(left: false, top: false, bottom: false, child: body!);
    }
    // Restore the body's prior lateral media while retaining Scaffold's top and
    // bottom adjustments. Its cover, metadata and action row keep full width.
    return Builder(builder: (context) {
      final media = MediaQuery.of(context);
      return MediaQuery(
        data: media.copyWith(
          padding: media.padding.copyWith(right: originalMedia.padding.right),
          viewPadding: media.viewPadding.copyWith(right: originalMedia.viewPadding.right),
        ),
        child: body!,
      );
    });
  }
}

/// The viewport can fill the space behind the title while its first item starts
/// below it. Insets are read inside the scrollable, not at the route boundary.
class NativeHeaderInset extends StatelessWidget {
  const NativeHeaderInset({super.key});

  static EdgeInsets paddingOf(BuildContext context, [EdgeInsets padding = EdgeInsets.zero]) =>
      padding.copyWith(top: padding.top + (context.dependOnInheritedWidgetOfExactType<_NativeHeaderInset>()?.top ?? 0));

  static ValueNotifier<int>? scrollEdgeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_NativeHeaderInset>()?.scrollEdge;

  @override
  Widget build(BuildContext context) => const SliverToBoxAdapter(child: NativeHeaderBoxInset());
}

class NativeHeaderBoxInset extends StatelessWidget {
  const NativeHeaderBoxInset({super.key});

  @override
  Widget build(BuildContext context) => SizedBox(height: NativeHeaderInset.paddingOf(context).top);
}

/// Gives the last settings row clearance inside its scrollable viewport.
class NativeSettingsFooter extends StatelessWidget {
  const NativeSettingsFooter({super.key});

  @override
  Widget build(BuildContext context) {
    final geometry = NativeWindowGeometryScope.geometryOf(context);
    if (geometry?.isDuoDevice != true) return const SizedBox.shrink();
    return SizedBox(height: MediaQuery.paddingOf(context).bottom + 16);
  }
}

class _NativeHeaderInset extends InheritedWidget {
  const _NativeHeaderInset({required this.top, required this.scrollEdge, required super.child});
  final double top;
  final ValueNotifier<int>? scrollEdge;

  @override
  bool updateShouldNotify(_NativeHeaderInset oldWidget) => top != oldWidget.top || scrollEdge != oldWidget.scrollEdge;
}

void _updateTitleEdge(int depth, ScrollMetrics metrics, ValueNotifier<int> edgeLevel) {
  if (depth == 0 && metrics.axisDirection == AxisDirection.down) {
    edgeLevel.value = (metrics.extentBefore / 3).round().clamp(0, 8);
  }
}

class _NativeTitleBackdrop extends StatefulWidget {
  const _NativeTitleBackdrop({required this.bar, required this.enabled, required this.bottomExtension, required this.builder});
  final PreferredSizeWidget bar;
  final bool enabled;
  final double bottomExtension;
  final Widget Function(PreferredSizeWidget header, ValueNotifier<int>? edgeLevel) builder;

  @override
  State<_NativeTitleBackdrop> createState() => _NativeTitleBackdropState();
}

class _NativeTitleBackdropState extends State<_NativeTitleBackdrop> {
  final edgeLevel = ValueNotifier<int>(0);
  MethodChannel? channel;

  @override
  void initState() {
    super.initState();
    edgeLevel.addListener(_update);
  }

  void _update() {
    if (widget.enabled) channel?.invokeMethod<void>('setEdgeProgress', edgeLevel.value / 8);
  }

  @override
  void didUpdateWidget(covariant _NativeTitleBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) channel = null;
  }

  @override
  void dispose() {
    edgeLevel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return widget.builder(
      PreferredSize(
        preferredSize: Size.fromHeight(AppBar.preferredHeightFor(context, widget.bar.preferredSize)),
        child: Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            if (widget.enabled && defaultTargetPlatform == TargetPlatform.iOS)
              Positioned.fill(
                bottom: -widget.bottomExtension,
                child: IgnorePointer(
                  child: UiKitView(
                    key: ValueKey(dark),
                    viewType: 'jhentai/title_backdrop',
                    hitTestBehavior: PlatformViewHitTestBehavior.transparent,
                    creationParams: dark,
                    creationParamsCodec: const StandardMessageCodec(),
                    onPlatformViewCreated: (id) {
                      if (!mounted) return;
                      channel = MethodChannel('jhentai/title_backdrop/$id');
                      _update();
                    },
                  ),
                ),
              ),
            widget.bar,
          ],
        ),
      ),
      edgeLevel,
    );
  }
}

class _NativeGlassMenuButton extends StatefulWidget {
  const _NativeGlassMenuButton({required this.label, required this.onPressed, required this.fallback});
  final String label;
  final VoidCallback onPressed;
  final Widget fallback;

  @override
  State<_NativeGlassMenuButton> createState() => _NativeGlassMenuButtonState();
}

class _NativeGlassMenuButtonState extends State<_NativeGlassMenuButton> {
  MethodChannel? channel;
  int? _tint;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tint = Theme.of(context).colorScheme.primary.toARGB32();
    if (tint != _tint) {
      _tint = tint;
      channel?.invokeMethod<void>('setTint', tint);
    }
  }

  @override
  void dispose() {
    channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.iOS) return widget.fallback;
    return Center(
      child: SizedBox.square(
        dimension: 44,
        child: UiKitView(
          key: ValueKey((widget.label, Theme.of(context).brightness)),
          viewType: 'jhentai/glass_menu',
          creationParams: {
            'label': widget.label,
            'dark': Theme.of(context).brightness == Brightness.dark,
            'icon': nativeIcon(Icons.menu),
            'tint': _tint,
          },
          creationParamsCodec: const StandardMessageCodec(),
          onPlatformViewCreated: (id) {
            if (!mounted) return;
            channel?.setMethodCallHandler(null);
            channel = MethodChannel('jhentai/glass_menu/$id')
              ..setMethodCallHandler((call) async {
                if (call.method == 'tap' && nativeRailPageIsVisible(this) && NativeRailScope.of(context)?.covered != true) {
                  widget.onPressed();
                }
              });
            channel?.invokeMethod<void>('setTint', _tint);
          },
        ),
      ),
    );
  }
}

class _NativeToolbarPlacement extends InheritedWidget {
  const _NativeToolbarPlacement({required this.useRail, required super.child});

  final bool useRail;

  @override
  bool updateShouldNotify(_NativeToolbarPlacement oldWidget) => oldWidget.useRail != useRail;
}

/// Keeps callbacks and state owned by the original widget, including GetBuilder updates.
class NativeToolbarControl extends StatelessWidget {
  const NativeToolbarControl({super.key, required this.id, required this.child, this.button, this.railChild = const SizedBox.shrink()});

  final String id;
  final Widget child;
  final GlassRailButton? button;
  final Widget railChild;

  @override
  Widget build(BuildContext context) {
    if (context.dependOnInheritedWidgetOfExactType<_NativeToolbarPlacement>()?.useRail != true) return child;
    final action = button ?? _railAction(context, id, child);
    return action == null ? child : NativeRailButtonSlot(button: action, child: railChild);
  }
}

GlassRailButton? _railAction(BuildContext context, String id, Widget? widget) {
  if (widget is Tooltip) return _railAction(context, id, widget.child);
  if (widget is NativeToolbarControl) return widget.button;
  if (widget is IconButton) {
    final icon = (widget.isSelected == true ? widget.selectedIcon ?? widget.icon : widget.icon);
    final iconData = _toolbarIcon(icon);
    // The hamburger is the leading entry point to the left drawer.
    if (iconData == Icons.menu) return null;
    final (symbol, label) = _railIcon(iconData);
    return GlassRailButton(id, symbol, widget.tooltip?.isNotEmpty == true ? widget.tooltip! : label, widget.onPressed ?? () {},
        icon: iconData, enabled: widget.onPressed != null);
  }
  if (widget is TextButton && widget.child is Text) {
    final label = _toolbarText(widget.child);
    if (label == null) return null;
    return GlassRailButton(id, label == 'OK'.tr ? 'checkmark' : 'text.bubble', label, widget.onPressed ?? () {},
        enabled: widget.onPressed != null);
  }
  if (widget is PopupMenuButton<dynamic>) {
    if (!widget.enabled) return null;
    // Preserve the callback's actual T even when the toolbar holds mixed menu types.
    final dynamic popup = widget;
    final onSelected = popup.onSelected as Function?;
    final items = <GlassRailMenuAction>[];
    for (final entry in widget.itemBuilder(context)) {
      if (entry is PopupMenuDivider) continue;
      if (entry is! PopupMenuItem<dynamic>) return null;
      final label = _toolbarText(entry.child);
      if (label == null) return null;
      final icon = _toolbarIcon(entry.child);
      items.add(GlassRailMenuAction('${items.length}', label, icon == null ? '' : _railIcon(icon).$1, () {
        entry.onTap?.call();
        final value = entry.value;
        if (value != null) onSelected?.call(value);
      }, icon: icon, selected: entry.value != null && widget.initialValue == entry.value, enabled: entry.enabled));
    }
    if (items.isEmpty) return null;
    final label = widget.tooltip;
    final icon = widget.icon is Icon ? (widget.icon as Icon).icon : Icons.more_horiz;
    final (symbol, _) = _railIcon(icon);
    return GlassRailButton(id, symbol, label == null || label.isEmpty ? MaterialLocalizations.of(context).moreButtonTooltip : label, () {},
        icon: icon, menu: items);
  }
  return null;
}

IconData? _toolbarIcon(Widget? widget) => switch (widget) {
      Icon() => widget.icon,
      Row() => widget.children.map(_toolbarIcon).nonNulls.firstOrNull,
      Stack() => widget.children.map(_toolbarIcon).nonNulls.firstOrNull,
      _ => null,
    };

String? _toolbarText(Widget? widget) => switch (widget) {
      Text() => widget.data ?? widget.textSpan?.toPlainText(),
      Center() => _toolbarText(widget.child),
      Padding() => _toolbarText(widget.child),
      ListTile() => _toolbarText(widget.title),
      Row() => widget.children.map(_toolbarText).nonNulls.firstOrNull,
      _ => null,
    };

(String, String) _railIcon(IconData? icon) => switch (icon) {
      Icons.send => ('location', 'jump'.tr),
      Icons.sort => ('arrow.up.arrow.down', 'orderBy'.tr),
      Icons.filter_alt_outlined || Icons.filter_alt => ('line.3.horizontal.decrease', 'filter'.tr),
      Icons.search => ('magnifyingglass', 'search'.tr),
      Icons.close => ('xmark', 'close'.tr),
      Icons.save => ('checkmark', 'save'.tr),
      Icons.add => ('plus', 'add'.tr),
      Icons.delete_outline_outlined || Icons.delete || Icons.delete_outline => ('trash', 'delete'.tr),
      Icons.copy => ('doc.on.doc', 'copy'.tr),
      Icons.share => ('square.and.arrow.up', 'share'.tr),
      Icons.help || Icons.help_outline => ('questionmark.circle', 'help'.tr),
      Icons.palette_outlined => ('paintpalette', 'tagSetDefaultColor'.tr),
      Icons.view_list || Icons.list => ('list.bullet', 'switch2ListMode'.tr),
      Icons.grid_view => ('square.grid.2x2', 'switch2GridMode'.tr),
      Icons.refresh => ('arrow.clockwise', 'refresh'.tr),
      Icons.done_all => ('checkmark.circle', 'multiSelect'.tr),
      Icons.play_arrow => ('play', 'resumeAllTasks'.tr),
      Icons.pause => ('pause', 'pauseAllTasks'.tr),
      Icons.more_vert || Icons.more_horiz || null => ('ellipsis', 'more'.tr),
      _ => ('circle', 'action'.tr),
    };

/// Use the same native rail as the root scroll action without changing the
/// button callback, size or page transition. Explicit page locations win.
class _NativeWindowFabLocation extends FloatingActionButtonLocation {
  final NativeWindowGeometry geometry;
  final bool allowRail;
  const _NativeWindowFabLocation(this.geometry, {required this.allowRail});
  @override
  Offset getOffset(ScaffoldPrelayoutGeometry scaffold) {
    final normal = FloatingActionButtonLocation.endFloat.getOffset(scaffold);
    final safeY = scaffold.scaffoldSize.height - geometry.safeArea.bottom - 16 - scaffold.floatingActionButtonSize.height;
    final protected = Offset(normal.dx, safeY >= 0 ? math.min(normal.dy, safeY) : normal.dy);
    if (!allowRail) {
      return protected;
    }
    final clearance = math.max(0.0, scaffold.scaffoldSize.height - protected.dy - scaffold.floatingActionButtonSize.height - 16);
    return geometry
            .railActionRect(scaffold.floatingActionButtonSize, bottomInset: clearance, availableHeight: scaffold.scaffoldSize.height)
            ?.topLeft ??
        protected;
  }
}
