import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../utils/search_util.dart';
import '../../../widget/native_glass_rail.dart';
import '../../base/base_page.dart';
import '../../layout/mobile_v2/mobile_layout_page_v2_state.dart';

/// Both dashboard variants share the same native toolbar and callbacks.
mixin DashboardGlassToolbar on BasePage {
  void openDashboardSearch() => openMobileSearch();

  void openDashboardMore() => MobileLayoutPageV2State.scaffoldKey.currentState?.openEndDrawer();

  bool usesDashboardGlass(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_GlassToolbarScope>()?.active == true;

  @override
  List<Widget> buildPageAppBarActions(BuildContext context) => usesDashboardGlass(context) ? const [] : super.buildPageAppBarActions(context);

  @override
  Widget buildPageChrome(BuildContext context, WidgetBuilder page) => NativeGlassRail(
        buttons: [
          GlassRailButton('search', 'magnifyingglass', 'search'.tr, openDashboardSearch, icon: Icons.search),
          GlassRailButton('filter', 'line.3.horizontal.decrease', 'filter'.tr, logic.handleTapFilterButton, icon: Icons.filter_alt_outlined),
          GlassRailButton('more', 'ellipsis', MaterialLocalizations.of(context).moreButtonTooltip, openDashboardMore, icon: Icons.more_vert),
        ],
        builder: (context, useRail) => _GlassToolbarScope(active: useRail, child: Builder(builder: page)),
      );
}

class _GlassToolbarScope extends InheritedWidget {
  const _GlassToolbarScope({required this.active, required super.child});

  final bool active;

  @override
  bool updateShouldNotify(_GlassToolbarScope oldWidget) => active != oldWidget.active;
}
