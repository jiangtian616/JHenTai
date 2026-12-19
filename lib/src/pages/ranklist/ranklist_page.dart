import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/pages/base/base_page.dart';
import 'package:jhentai/src/pages/ranklist/ranklist_page_logic.dart';
import 'package:jhentai/src/pages/ranklist/ranklist_page_state.dart';
import 'package:jhentai/src/widget/native_glass_rail.dart';
import 'package:jhentai/src/widget/native_window_scaffold.dart';

class RanklistPage extends BasePage {
  const RanklistPage({
    Key? key,
    bool showMenuButton = false,
    bool showTitle = false,
    bool showScroll2TopButton = true,
  }) : super(
          key: key,
          showMenuButton: showMenuButton,
          showTitle: showTitle,
          showJumpButton: true,
          showScroll2TopButton: showScroll2TopButton,
        );

  @override
  RanklistPageLogic get logic =>
      Get.put<RanklistPageLogic>(RanklistPageLogic(), permanent: true);

  @override
  RanklistPageState get state => Get.find<RanklistPageLogic>().state;

  @override
  AppBar? buildAppBar(BuildContext context) {
    final canJump = state.galleries.isNotEmpty;
    return AppBar(
      title: Text('${state.ranklistType.name.tr} ${'ranklist'.tr}'),
      centerTitle: true,
      leading: showMenuButton ? super.buildAppBarMenuButton(context) : null,
      actions: [
        NativeToolbarControl(
          id: 'rankJump',
          button: GlassRailButton(
              'rankJump', 'location', 'jump'.tr, logic.handleTapJumpButton,
              icon: Icons.send, enabled: canJump),
          child: canJump
              ? IconButton(
                  icon: const Icon(Icons.send, size: 20),
                  onPressed: logic.handleTapJumpButton)
              : const SizedBox.shrink(),
        ),
        NativeToolbarControl(
          id: 'rankSort',
          button: GlassRailButton(
            'rankSort',
            'ellipsis',
            'ranklist'.tr,
            () {},
            icon: Icons.more_vert,
            menu: [
              for (final type in RanklistType.values)
                GlassRailMenuAction(type.name, type.name.tr, '',
                    () => logic.handleChangeRanklist(type),
                    selected: type == state.ranklistType),
            ],
          ),
          child: PopupMenuButton<RanklistType>(
            tooltip: 'ranklist'.tr,
            initialValue: state.ranklistType,
            onSelected: logic.handleChangeRanklist,
            itemBuilder: (context) => [
              for (final type in RanklistType.values)
                PopupMenuItem(
                    value: type, child: Center(child: Text(type.name.tr))),
            ],
          ),
        ),
      ],
    );
  }
}
