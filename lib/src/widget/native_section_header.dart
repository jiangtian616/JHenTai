import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Only installed for roots whose transition is owned by the UIKit browser.
class NativeSectionHeader extends InheritedNotifier<ValueNotifier<double>> {
  const NativeSectionHeader({super.key, required super.notifier, required super.child});

  static double? centerOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NativeSectionHeader>()?.notifier?.value;

  static double top(double center) => math.max(0, center - 22);
  static double height(double center) => top(center) + 44;
}
