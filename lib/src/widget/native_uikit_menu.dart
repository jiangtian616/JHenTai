import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:get/get_navigation/src/routes/get_transition_mixin.dart';

import '../setting/preference_setting.dart';
import '../setting/style_setting.dart';
import '../utils/native_window_geometry.dart';
import 'adaptive_split_view.dart';
import 'content_swipe_back.dart';
import 'native_glass_rail.dart';
import 'native_section_header.dart';

/// Translates settings rows into values UIKit can display and actions Dart owns.
class NativeMenuRows {
  final rows = <Map<String, Object?>>[];
  final _actions = <String, VoidCallback>{};

  void select(String id) => _actions[id]?.call();

  void item(String id,
      {String? title,
      String? subtitle,
      IconData? trailingIcon,
      VoidCallback? action,
      VoidCallback? destructiveAction}) {
    rows.add({
      'id': id,
      'title': title ?? id.tr,
      'subtitle': subtitle,
      'trailingIcon': nativeIcon(trailingIcon),
      'selectable': action != null,
      if (destructiveAction != null) 'destructiveAction': true,
    });
    if (action != null) _actions[id] = action;
    if (destructiveAction != null)
      _actions['$id:destructive'] = destructiveAction;
  }

  void toggle(String id, bool value, ValueChanged<bool> save,
      {String? subtitle, bool canChange = true}) {
    rows.add({
      'id': id,
      'title': id.tr,
      'subtitle': subtitle,
      'isOn': value,
      'canChange': canChange
    });
    _actions['$id:true'] = () => save(true);
    _actions['$id:false'] = () => save(false);
  }

  void switchTile(String id, SwitchListTile tile) {
    final onChanged = tile.onChanged;
    if (onChanged == null) {
      item(id, subtitle: (tile.subtitle as Text?)?.data);
      return;
    }
    toggle(id, tile.value, onChanged, subtitle: (tile.subtitle as Text?)?.data);
  }

  void dropdownTile<T>(String id, ListTile tile) {
    final trailing = tile.trailing;
    final dropdown = (trailing is Container ? trailing.child : trailing)
        as DropdownButton<T>;
    final onChanged = dropdown.onChanged;
    choose<T?>(
      id,
      dropdown.value,
      [
        for (final option in dropdown.items ?? <DropdownMenuItem<T>>[])
          (
            option.value,
            (option.child as Text).data!,
            option.enabled && onChanged != null
          )
      ],
      (value) => onChanged?.call(value),
      subtitle: (tile.subtitle as Text?)?.data,
    );
  }

  void edit(String id, BuildContext context, WidgetBuilder editor,
      {String? subtitle, String? title}) {
    final label = title ?? id.tr;
    item(id,
        title: label,
        subtitle: subtitle,
        trailingIcon: Icons.keyboard_arrow_right, action: () {
      showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(label),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          content: SizedBox(
              width: 420,
              child: SingleChildScrollView(child: Builder(builder: editor))),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(
                    MaterialLocalizations.of(dialogContext).closeButtonLabel)),
          ],
        ),
      );
    });
  }

  void choose<T>(String id, T current, List<(T, String, bool)> choices,
      ValueChanged<T> save,
      {String? subtitle, String? title}) {
    final options = <Map<String, Object?>>[];
    var selected = '';
    for (final (index, (value, label, enabled)) in choices.indexed) {
      final choiceId = '$id:$index';
      if (current == value) selected = label;
      options.add({
        'id': choiceId,
        'title': label,
        'selected': current == value,
        'enabled': enabled
      });
      if (enabled) _actions[choiceId] = () => save(value);
    }
    rows.add({
      'id': id,
      'title': title ?? id.tr,
      'subtitle': subtitle,
      'value': selected,
      'choices': options
    });
  }
}

/// Bridges [AdaptiveUIKitSettings] directly into a native UIKit settings controller.
class NativeSettingHostScope extends InheritedWidget {
  const NativeSettingHostScope({
    super.key,
    required this.subpageId,
    required this.publish,
    required super.child,
  });

  final String subpageId;
  final void Function(String id, String title, List<Map<String, Object?>> rows, ValueChanged<String> select) publish;

  static NativeSettingHostScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NativeSettingHostScope>();

  @override
  bool updateShouldNotify(NativeSettingHostScope oldWidget) =>
      subpageId != oldWidget.subpageId || publish != oldWidget.publish;
}

/// Uses the native settings UI on Duo with the current appearance preference.
class AdaptiveUIKitSettings extends StatelessWidget {
  const AdaptiveUIKitSettings(
      {super.key,
      required this.title,
      required this.buildRows,
      required this.fallback});

  final String title;
  final NativeMenuRows Function(BuildContext context) buildRows;
  final WidgetBuilder fallback;

  @override
  Widget build(BuildContext context) {
    final nativeHost = NativeSettingHostScope.maybeOf(context);
    if (nativeHost != null) {
      return Obx(() {
        final menu = buildRows(context);
        nativeHost.publish(nativeHost.subpageId, title, menu.rows, menu.select);
        return const SizedBox.shrink();
      });
    }
    final window = NativeWindowGeometryScope.controllerOf(context)?.value;
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.iOS ||
        window?.isDuoDevice != true ||
        window?.supportsLiquidGlass != true) {
      return fallback(context);
    }

    final backLabel = MaterialLocalizations.of(context).backButtonTooltip;
    void back() => Navigator.maybePop(context);
    return Obx(() => !styleSetting.dashboardLiquidGlass.value
        ? fallback(context)
        : NativeGlassRail(
            buttons: [
              GlassRailButton('back', 'chevron.left', backLabel, back,
                  icon: Icons.arrow_back_ios_new)
            ],
            builder: (context, useRail) => Obx(() {
              if (!styleSetting.dashboardLiquidGlass.value) {
                return fallback(context);
              }
              final menu = buildRows(context);
              return NativeUIKitMenu(
                title: title,
                rows: menu.rows,
                select: menu.select,
                leadingAction: useRail ? null : back,
                leadingLabel: backLabel,
              );
            }),
          ));
  }
}

/// A native menu draws its header and rows and owns all scroll gestures.
class NativeUIKitMenu extends StatefulWidget {
  const NativeUIKitMenu({
    super.key,
    required this.title,
    required this.rows,
    required this.select,
    this.leadingAction,
    this.leadingLabel,
    this.leadingSymbol,
    this.leadingIcon = Icons.arrow_back_ios_new,
    this.topSpacing = 16,
  });

  final String title;
  final List<Map<String, Object?>> rows;
  final ValueChanged<String> select;
  final VoidCallback? leadingAction;
  final String? leadingLabel;
  final String? leadingSymbol;
  final IconData leadingIcon;
  final double topSpacing;

  @override
  State<NativeUIKitMenu> createState() => _NativeUIKitMenuState();
}

class _NativeUIKitMenuState extends State<NativeUIKitMenu> {
  static final _gestures = <Factory<OneSequenceGestureRecognizer>>{
    Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
  };
  MethodChannel? _channel;
  Map<String, Object?> _data = const {};
  CupertinoBackGestureController<dynamic>? _gesture;
  GetPageRoute<dynamic>? _gestureRoute;
  bool _hasBeenSelected = false;

  void _bind(int id) {
    if (!mounted) return;
    _channel = MethodChannel('jhentai/native_menu/$id')
      ..setMethodCallHandler((call) async {
        if (!mounted) return;
        switch (call.method) {
          case 'action':
            if (!nativeRailPageIsVisible(this) ||
                NativeRailScope.of(context)?.covered == true) return;
            final id = call.arguments as String;
            if (id == 'leading') {
              widget.leadingAction?.call();
            } else {
              widget.select(id);
            }
          case 'backStart':
            final route = ModalRoute.of(context);
            if (_gesture != null ||
                route is! GetPageRoute ||
                !route.isCurrent ||
                route.popGesture == false ||
                !route.popGestureEnabled ||
                route.popDisposition != RoutePopDisposition.pop ||
                NativeRailScope.of(context)?.covered == true) return;
            // ignore: invalid_use_of_protected_member
            final animation = route.controller;
            final navigator = route.navigator;
            if (animation != null && navigator != null) {
              _gestureRoute = route;
              _gesture = CupertinoBackGestureController(
                  navigator: navigator, controller: animation);
            }
          case 'backUpdate':
            _gesture?.dragUpdate((call.arguments as num).toDouble());
          case 'backEnd':
            final gesture = _gesture;
            final route = _gestureRoute;
            _gesture = null;
            _gestureRoute = null;
            if (gesture == null || !gesture.navigator.mounted) return;
            if (route?.isCurrent == true) {
              gesture.dragEnd((call.arguments as num).toDouble());
            } else {
              gesture.navigator.didStopUserGesture();
            }
        }
      });
    _channel?.invokeMethod<void>('configure', _data);
  }

  void _update(Map<String, Object?> next) {
    if (const DeepCollectionEquality().equals(_data, next)) return;
    _data = next;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_data, next)) {
        _channel?.invokeMethod<void>('configure', next);
      }
    });
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    final navigator = _gesture?.navigator;
    if (navigator != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (navigator.mounted) navigator.didStopUserGesture();
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Offstage tabs can lay out their contents before the first selection.
    // Create the UIKit surface when it can receive its first visible frame.
    _hasBeenSelected =
        _hasBeenSelected || NativeRailSectionVisibility.isSelected(context);
    if (!_hasBeenSelected) return const SizedBox.expand();
    final material = Theme.of(context);
    final theme = material.colorScheme;
    final window = NativeWindowGeometryScope.geometryOf(context);
    final media = MediaQuery.of(context);
    final trailing = NativeWindowPane.isTrailing(context);
    final inline = window?.hasInlineHeader == true;
    final center = NativeSectionHeader.centerOf(context);
    final paneTop =
        window?.rightRail == null ? media.padding.top : window!.pageTopInset;
    final railInset = window?.glassRailContentInset ?? 0.0;
    final bodyRight =
        trailing ? (railInset > 0 ? railInset : media.padding.right) : 0.0;
    final sectionTitle = center != null || window?.rightRail != null;
    final resolvedCenter = center ?? (inline ? window!.headerTopInset + 29.0 : paneTop + 22.0);
    _update({
      'title': widget.title,
      'rows': widget.rows,
      'dark': theme.brightness == Brightness.dark,
      'background': material.scaffoldBackgroundColor.toARGB32(),
      'foreground': theme.onSurface.toARGB32(),
      'secondary': theme.onSurfaceVariant.toARGB32(),
      'accent': theme.primary.toARGB32(),
      'titleSize': sectionTitle ? 17.0 :
          (material.appBarTheme.titleTextStyle ?? material.textTheme.titleLarge)
                  ?.fontSize ??
              22,
      'titleBold': false,
      'sectionTitle': sectionTitle,
      'rowTitleSize': (material.listTileTheme.titleTextStyle ??
                  material.textTheme.bodyLarge)
              ?.fontSize ??
          16,
      'rowSubtitleSize': (material.listTileTheme.subtitleTextStyle ??
                  material.textTheme.bodyMedium)
              ?.fontSize ??
          14,
      'rowTopSpacing': widget.topSpacing,
      'choiceIcon': nativeIcon(Icons.arrow_drop_down),
      'height': center != null
          ? NativeSectionHeader.height(center)
          : (sectionTitle ? NativeSectionHeader.height(resolvedCenter) : inline ? window!.headerHeight + 7 : paneTop + kToolbarHeight),
      'headerStart': center != null
          ? NativeSectionHeader.top(center)
          : (sectionTitle ? NativeSectionHeader.top(resolvedCenter) : inline ? window!.headerTopInset + 7 : paneTop),
      'headerRight':
          inline && trailing ? window!.headerTrailingWidth : bodyRight,
      'bodyRight': bodyRight,
      'bodyBottom': window?.safeArea.bottom ?? media.padding.bottom,
      'localHeader': widget.leadingAction != null,
      'showMore': false,
      'leadingAction': 'leading',
      'leadingSymbol': widget.leadingSymbol,
      'leadingIcon': nativeIcon(widget.leadingIcon),
      'backLabel': widget.leadingLabel,
      'swipeBack': preferenceSetting.enableSwipeBackGesture.value &&
          ModalRoute.of(context)?.canPop == true,
    });
    return AdaptivePaneRouteVisibility(
        child: ContentSwipeBackExclusion(
      child: UiKitView(
        viewType: 'jhentai/native_menu',
        creationParams: _data,
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: _bind,
        gestureRecognizers: _gestures,
      ),
    ));
  }
}
