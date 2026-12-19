import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/painting.dart' show MatrixUtils;

import 'native_glass_rail.dart';

/// Paint the vertical thumb at the window edge, even when the source list
/// ends before the rail. The list retains its own viewport and hit testing.
class WindowEdgeScrollbar extends StatefulWidget {
  const WindowEdgeScrollbar({super.key, required this.child});
  final Widget child;

  @override
  State<WindowEdgeScrollbar> createState() => _WindowEdgeScrollbarState();
}

class _WindowEdgeScrollbarState extends State<WindowEdgeScrollbar> with SingleTickerProviderStateMixin {
  final _overlay = OverlayPortalController();
  late final _opacity = AnimationController(vsync: this, duration: const Duration(milliseconds: 200));
  late final _painter = ScrollbarPainter(
    color: const Color(0x99757575),
    fadeoutOpacityAnimation: _opacity,
    thickness: CupertinoScrollbar.defaultThickness,
    crossAxisMargin: 3,
    radius: CupertinoScrollbar.defaultRadius,
    scrollbarOrientation: ScrollbarOrientation.right,
    ignorePointer: true,
  );
  Timer? _fade;
  bool _showScheduled = false;

  bool _onScroll(ScrollNotification notification) {
    final metrics = notification.metrics;
    if (notification.depth != 0 || metrics.axis != Axis.vertical || metrics.maxScrollExtent <= metrics.minScrollExtent) {
      return false;
    }
    _painter.update(metrics, metrics.axisDirection);
    _opacity.forward();
    _fade?.cancel();
    _fade = Timer(const Duration(milliseconds: 600), _opacity.reverse);
    if (!_overlay.isShowing && !_showScheduled) {
      _showScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showScheduled = false;
        if (mounted) {
          _overlay.show();
        }
      });
    }
    return false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _painter
      ..textDirection = Directionality.of(context)
      ..color = Theme.of(context).brightness == Brightness.dark ? const Color(0x99FFFFFF) : const Color(0x99000000);
  }

  @override
  void dispose() {
    _fade?.cancel();
    _painter.dispose();
    _opacity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => OverlayPortal.overlayChildLayoutBuilder(
        controller: _overlay,
        overlayLocation: OverlayChildLocation.rootOverlay,
        overlayChildBuilder: (context, layout) {
          if (!nativeRailPageIsVisible(this)) {
            return const SizedBox.shrink();
          }
          final bounds = MatrixUtils.transformRect(layout.childPaintTransform, Offset.zero & layout.childSize);
          return IgnorePointer(
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: EdgeInsets.only(top: bounds.top.clamp(0, layout.overlaySize.height).toDouble()),
                child: CustomPaint(
                  painter: _painter,
                  size: Size(8, bounds.height),
                ),
              ),
            ),
          );
        },
        child: NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.child),
      );
}
