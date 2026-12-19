import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../base/base_page.dart';
import '../../model/gallery_page.dart';
import '../../widget/native_glass_rail.dart';
import '../../widget/native_window_scaffold.dart';
import 'favorite_page_logic.dart';
import 'favorite_page_state.dart';

class FavoritePage extends BasePage {
  const FavoritePage({
    Key? key,
    bool showMenuButton = false,
    bool showTitle = false,
    String? name,
  }) : super(
          key: key,
          showMenuButton: showMenuButton,
          showJumpButton: true,
          showFilterButton: true,
          showScroll2TopButton: true,
          showTitle: showTitle,
          name: name,
        );

  @override
  FavoritePageLogic get logic => Get.put<FavoritePageLogic>(FavoritePageLogic(), permanent: true);

  @override
  FavoritePageState get state => Get.find<FavoritePageLogic>().state;

  @override
  List<Widget> buildAppBarActions() {
    final hasGalleries = state.galleries.isNotEmpty;
    final jump = IconButton(icon: const Icon(Icons.send, size: 20), onPressed: logic.handleTapJumpButton);
    return [
      NativeToolbarControl(
        id: 'favoriteJump',
        button: GlassRailButton('favoriteJump', 'calendar.badge.clock', 'jump'.tr, logic.handleTapJumpButton, icon: Icons.calendar_month, enabled: hasGalleries),
        child: hasGalleries ? jump : const SizedBox.shrink(),
      ),
      NativeToolbarControl(
        id: 'favoriteSort',
        button: GlassRailButton('favoriteSort', 'arrow.up.arrow.down', 'orderBy'.tr, logic.handleChangeSortOrder,
            icon: Icons.sort, enabled: hasGalleries, menu: [
          for (final order in FavoriteSortOrder.values)
            GlassRailMenuAction(order.name, order.name.tr, '', () => logic.applySortOrder(order),
                selected: order == state.favoriteSortOrder),
        ]),
        child: hasGalleries
            ? IconButton(icon: const Icon(Icons.sort), onPressed: logic.handleChangeSortOrder)
            : const SizedBox.shrink(),
      ),
      IconButton(icon: const Icon(Icons.filter_alt_outlined, size: 28), onPressed: logic.handleTapFilterButton),
    ];
  }
}
