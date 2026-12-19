import 'package:flutter/material.dart';
import '../utils/native_window_geometry.dart';

/// The drawer's moving left edge clips the native view without changing its
/// layout or restarting UIKit's interaction animation.
class DrawerRailOcclusion extends StatelessWidget {
  const DrawerRailOcclusion({super.key, required this.frame, required this.child});

  final Rect frame;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final controller = NativeWindowGeometryScope.controllerOf(context);
    if (controller == null) {
      return child;
    }
    return ClipRect(
      clipper: _DrawerEdgeClipper(frame.left, controller.quickSearchDrawerEdge),
      child: child,
    );
  }
}

class _DrawerEdgeClipper extends CustomClipper<Rect> {
  _DrawerEdgeClipper(this.left, this.edge) : super(reclip: edge);

  final double left;
  final ValueNotifier<double?> edge;

  @override
  Rect getClip(Size size) {
    final position = edge.value;
    return Rect.fromLTWH(0, 0, position == null ? size.width : (position - left).clamp(0.0, size.width), size.height);
  }

  @override
  bool shouldReclip(_DrawerEdgeClipper oldClipper) => left != oldClipper.left || edge != oldClipper.edge;
}
