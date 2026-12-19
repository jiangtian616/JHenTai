import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:get/get.dart';
import 'package:get/get_navigation/src/routes/get_transition_mixin.dart';

import '../setting/preference_setting.dart';

/// Drives a Flutter route from a UIKit surface that owns its scroll gestures.
class NativeSurfaceBackGesture {
  CupertinoBackGestureController<dynamic>? _gesture;
  GetPageRoute<dynamic>? _route;

  void begin(BuildContext context) {
    final route = ModalRoute.of(context);
    if (_gesture != null || route is! GetPageRoute || !route.isCurrent ||
        route.popGesture == false || !route.popGestureEnabled || route.popDisposition != RoutePopDisposition.pop) {
      return;
    }
    // ignore: invalid_use_of_protected_member
    final animation = route.controller;
    final navigator = route.navigator;
    if (animation == null || navigator == null) return;
    _route = route;
    _gesture = CupertinoBackGestureController(navigator: navigator, controller: animation);
  }

  void update(double delta) => _gesture?.dragUpdate(delta);

  void end(double velocity) {
    final gesture = _gesture;
    final route = _route;
    _gesture = null;
    _route = null;
    if (gesture == null || !gesture.navigator.mounted) return;
    if (route?.isCurrent == true) {
      gesture.dragEnd(velocity);
    } else {
      gesture.navigator.didStopUserGesture();
    }
  }

  void dispose() {
    final navigator = _gesture?.navigator;
    _gesture = null;
    _route = null;
    if (navigator == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (navigator.mounted) navigator.didStopUserGesture();
    });
  }
}

/// Adds a content-area gesture alongside GetX's existing edge gesture.
class ContentSwipeBack extends StatefulWidget {
  const ContentSwipeBack({super.key, required this.child});

  final Widget child;

  @override
  State<ContentSwipeBack> createState() => _ContentSwipeBackState();
}

class _ContentSwipeBackState extends State<ContentSwipeBack> {
  late final _recognizer = _ContentBackDrag()
    ..onStart = _start
    ..onUpdate = _update
    ..onEnd = _end
    ..onCancel = _cancel;

  CupertinoBackGestureController<dynamic>? _gesture;
  GetPageRoute<dynamic>? _route;
  double _direction = 1;
  double _width = 0;

  void _pointerDown(BuildContext context, PointerDownEvent event) {
    final route = ModalRoute.of(context);
    if (_recognizer.tracking ||
        !preferenceSetting.enableSwipeBackGesture.isTrue ||
        route is! GetPageRoute ||
        route.popGesture == false ||
        !_canStart(route) ||
        MediaQuery.viewInsetsOf(context).bottom > 0) {
      return;
    }

    final width = context.size!.width;
    final fromLeft = Directionality.of(context) == TextDirection.ltr;
    final padding = MediaQuery.paddingOf(context);
    final leading = fromLeft ? event.localPosition.dx : width - event.localPosition.dx;
    final edgeWidth = math.max(20.0, math.max(fromLeft ? padding.left : padding.right, route.gestureWidth?.call(context) ?? 0));
    // The existing edge recognizer owns its strip. Scaffold drawer recognizers
    // are deeper in the tree and can claim their horizontal drag first.
    if (leading <= edgeWidth) return;

    final hits = HitTestResult();
    GestureBinding.instance.hitTestInView(hits, event.position, event.viewId);
    if (hits.path.any((hit) {
      final target = hit.target;
      return target is RenderEditable ||
          (target is _BackSwipeExclusion && hit is BoxHitTestEntry && (target.excludes?.call(hit.localPosition) ?? true));
    })) return;

    _route = route;
    _width = width;
    _direction = fromLeft ? 1 : -1;
    _recognizer.direction = _direction;
    _recognizer.gestureSettings = MediaQuery.gestureSettingsOf(context);
    _recognizer.addPointer(event);
  }

  bool _canStart(GetPageRoute<dynamic> route) =>
      route.isCurrent && route.popGestureEnabled && route.popDisposition == RoutePopDisposition.pop;

  void _start(DragStartDetails _) {
    final route = _route;
    if (route == null || !_canStart(route)) return;
    // Use the same route animation and completion logic as GetX's edge detector.
    // ignore: invalid_use_of_protected_member
    final animation = route.controller;
    if (animation != null) _gesture = CupertinoBackGestureController(navigator: route.navigator!, controller: animation);
  }

  void _update(DragUpdateDetails details) => _gesture?.dragUpdate(_direction * details.primaryDelta! / _width);

  void _end(DragEndDetails details) => _finish(_direction * details.velocity.pixelsPerSecond.dx / _width);

  // A cancelled pointer (for example on fold or interruption) always springs back.
  void _cancel() => _finish(-1);

  void _finish(double velocity) {
    final gesture = _gesture;
    final route = _route;
    _gesture = null;
    _route = null;
    if (gesture == null) return;
    if (route?.isActive != true || route?.isCurrent != true) {
      if (gesture.navigator.mounted) gesture.navigator.didStopUserGesture();
    } else {
      gesture.dragEnd(velocity);
    }
  }

  @override
  void dispose() {
    _recognizer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) => _pointerDown(context, event),
      child: widget.child,
    );
  }
}

class _ContentBackDrag extends HorizontalDragGestureRecognizer {
  _ContentBackDrag() : super(supportedDevices: {PointerDeviceKind.touch}) {
    dragStartBehavior = DragStartBehavior.down;
    onlyAcceptDragOnThreshold = true;
  }

  double direction = 1;
  Offset _travel = Offset.zero;
  int? _pointer;
  bool _horizontal = false;
  bool get tracking => _pointer != null;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _pointer = event.pointer;
    _travel = Offset.zero;
    _horizontal = false;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent && !_horizontal) {
      _travel += event.delta;
      final forward = _travel.dx * direction;
      final vertical = _travel.dy.abs();
      final slop = computeHitSlop(event.kind, gestureSettings);
      // Give child scrollables the usual slop first. Reject vertical and reverse drags.
      if (vertical >= slop && vertical >= forward || forward <= -slop) {
        // A single-member arena may already have accepted us. Cancel pointer
        // tracking as well so a later change of direction cannot start a pop.
        super.handleEvent(PointerCancelEvent(pointer: event.pointer));
        return;
      }
      _horizontal = forward >= slop * 1.35 && forward >= vertical * 1.25;
    }
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind kind, double? deviceTouchSlop) => _horizontal;

  @override
  void didStopTrackingLastPointer(int pointer) {
    _pointer = null;
    super.didStopTrackingLastPointer(pointer);
  }
}

/// Marks horizontal content that owns swipes starting within its bounds.
class ContentSwipeBackExclusion extends SingleChildRenderObjectWidget {
  const ContentSwipeBackExclusion({super.key, this.excludes, required super.child});

  final bool Function(Offset localPosition)? excludes;

  @override
  RenderObject createRenderObject(BuildContext context) => _BackSwipeExclusion()..excludes = excludes;

  @override
  void updateRenderObject(BuildContext context, _BackSwipeExclusion renderObject) {
    renderObject.excludes = excludes;
  }
}

class _BackSwipeExclusion extends RenderProxyBoxWithHitTestBehavior {
  _BackSwipeExclusion() : super(behavior: HitTestBehavior.translucent);

  bool Function(Offset localPosition)? excludes;
}
