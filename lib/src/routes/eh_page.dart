import 'package:get/get.dart';

import '../widget/content_swipe_back.dart';
import '../widget/native_glass_rail.dart';

enum Side {
  left,
  right,
  fullScreen,
}

class EHPage extends GetPage {
  /// in tablet layout, the side this page on.
  final Side side;

  /// used when pushing a new route to right screen
  final bool offAllBefore;
  final bool fullWidthBack;

  EHPage({
    required super.name,
    required GetPageBuilder page,
    this.fullWidthBack = true,
    this.side = Side.right,
    this.offAllBefore = true,
    super.transition,
    super.popGesture,
    super.showCupertinoParallax,
  }) : super(page: () => NativeRailRouteContent(child: fullWidthBack ? ContentSwipeBack(child: page()) : page()));
}
