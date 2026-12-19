import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../routes/eh_page.dart';

/// Compact routes use the same page configuration and GetX defaults as the
/// fixed phone root Navigator. Wide panes keep their existing transition.
GetPageRoute<T> adaptivePageRoute<T>({
  required EHPage page,
  required RouteSettings settings,
  required bool compact,
  required bool popGesture,
  required Transition wideTransition,
  required Duration wideDuration,
  bool wideParallax = false,
  bool wideInteractiveBack = false,
  bool wideNativeDetail = false,
}) {
  if (compact) {
    // This is the generator used by GetMaterialApp for fixed phone routes.
    // Keep page settings, bindings, middleware and transitions in one place.
    return PageRedirect(settings: settings).page<T>();
  }
  final useWideSwipe =
      wideInteractiveBack && page.fullWidthBack && page.popGesture != false;
  return GetPageRoute<T>(
    settings: settings,
    page: page.page,
    popGesture: popGesture || useWideSwipe,
    transition: wideTransition,
    customTransition: useWideSwipe || wideNativeDetail
        ? _PaneSwipeTransition(opaqueSurface: wideNativeDetail)
        : null,
    transitionDuration: wideDuration,
    showCupertinoParallax: wideParallax && page.showCupertinoParallax,
  );
}

/// Wide detail panes keep their normal fade and slide only under a back gesture.
class _PaneSwipeTransition extends CustomTransition {
  _PaneSwipeTransition({required this.opaqueSurface});

  final bool opaqueSurface;
  static final _slide =
      Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero);

  @override
  Widget buildTransition(
      BuildContext context,
      Curve? curve,
      Alignment? alignment,
      Animation<double> animation,
      Animation<double> secondaryAnimation,
      Widget child) {
    return ValueListenableBuilder(
      valueListenable: Navigator.of(context).userGestureInProgressNotifier,
      child: child,
      builder: (context, swiping, child) => FadeTransition(
        opacity: swiping || opaqueSurface
            ? kAlwaysCompleteAnimation
            : animation.drive(CurveTween(curve: curve ?? Curves.linear)),
        child: SlideTransition(
          // Hold the dismissed endpoint when GetX releases the gesture lock.
          position: swiping
              ? animation.drive(_slide)
              : opaqueSurface && animation.status != AnimationStatus.dismissed
                  ? animation
                      .drive(CurveTween(curve: curve ?? Curves.easeOutCubic))
                      .drive(_slide)
                  : _dismissedSlide(animation),
          textDirection: Directionality.of(context),
          child: child,
        ),
      ),
    );
  }

  Animation<Offset> _dismissedSlide(Animation<double> animation) =>
      animation.status == AnimationStatus.dismissed
          ? const AlwaysStoppedAnimation(Offset(1, 0))
          : const AlwaysStoppedAnimation(Offset.zero);
}

/// Match the outgoing phone route as well: the home route does not slide,
/// while a Cupertino search route supplies the usual back-page parallax.
bool usesPhoneParallax(Route<dynamic>? source, Route<dynamic>? destination) =>
    source is GetPageRoute &&
    source.transition == Transition.cupertino &&
    destination is GetPageRoute &&
    destination.showCupertinoParallax;
