import '../../service/native_browse_service.dart';
import '../../widget/native_glass_rail.dart';
import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/pages/layout/mobile_v2/notification/tap_menu_button_notification.dart';
import 'package:jhentai/src/setting/style_setting.dart';
import 'package:jhentai/src/service/log.dart';
import 'package:jhentai/src/widget/eh_wheel_speed_controller.dart';

import '../../config/ui_config.dart';
import '../../mixin/scroll_to_top_logic_mixin.dart';
import '../../mixin/scroll_to_top_page_mixin.dart';
import '../../mixin/scroll_to_top_state_mixin.dart';
import '../../widget/eh_gallery_collection.dart';
import '../../widget/native_gallery_list.dart';
import '../../widget/scroll_body_safe_area.dart';
import '../../widget/loading_state_indicator.dart' hide WidgetBuilder;
import 'base_page_logic.dart';
import 'base_page_state.dart';

abstract class BasePage<L extends BasePageLogic, S extends BasePageState> extends StatelessWidget with Scroll2TopPageMixin {
  /// For mobile layout v2
  final bool showMenuButton;
  final bool showJumpButton;
  final bool showFilterButton;
  final bool showScroll2TopButton;
  final bool showTitle;
  final String? name;

  const BasePage({
    Key? key,
    this.showMenuButton = false,
    this.showJumpButton = false,
    this.showFilterButton = false,
    this.showScroll2TopButton = false,
    this.showTitle = false,
    this.name,
  }) : super(key: key);

  L get logic;

  S get state;

  @override
  Scroll2TopLogicMixin get scroll2TopLogic => logic;

  @override
  Scroll2TopStateMixin get scroll2TopState => state;

  bool get supportsNativeList => true;

  bool usesNativeList(BuildContext context) {
    final supported = NativeGalleryList.isEnabled(context);
    return supportsNativeList && supported;
  }

  @override
  Widget build(BuildContext context) {
    return GetBuilder<L>(
      global: false,
      init: logic,
      builder: (_) => buildPageChrome(
        context,
        (context) => Obx(() {
          final native = usesNativeList(context);
          return NativeWindowScaffold(
            scrollsUnderHeader: true,
            avoidBodyRight: !native,
            backgroundColor: UIConfig.backGroundColor(context),
            appBar: showFilterButton || showJumpButton || showMenuButton || showTitle ? buildAppBar(context) : null,
            body: ScrollBodySafeArea(extendToBottom: styleSetting.isInTabletLayout, extendToRight: native, child: buildBody(context)),
            floatingActionButton: showScroll2TopButton ? buildFloatingActionButton() : null,
          );
        }),
      ),
    );
  }

  AppBar? buildAppBar(BuildContext context) {
    return AppBar(
      leading: showMenuButton ? buildAppBarMenuButton(context) : null,
      title: showTitle ? Text(name!) : null,
      centerTitle: true,
      actions: buildPageAppBarActions(context),
    );
  }

  Widget buildPageChrome(BuildContext context, WidgetBuilder page) => page(context);

  List<Widget> buildPageAppBarActions(BuildContext context) => buildAppBarActions();

  Widget buildAppBarMenuButton(BuildContext context) {
    return IconButton(
      icon: Icon(Icons.menu, size: 20),
      onPressed: () => TapMenuButtonNotification().dispatch(context),
    );
  }

  List<Widget> buildAppBarActions() {
    return [
      if (showJumpButton && state.galleries.isNotEmpty) IconButton(icon: Icon(Icons.send, size: 20), onPressed: logic.handleTapJumpButton),
      if (showFilterButton)
        NativeToolbarControl(
          id: 'filter',
          button: GlassRailButton('filter', 'line.3.horizontal.decrease', 'filter'.tr, logic.handleTapFilterButton,
            emphasized: state.searchConfigInitCompleter.isCompleted && NativeBrowseService.hasActiveFilters(state.searchConfig)),
          child: IconButton(icon: const Icon(Icons.filter_alt_outlined, size: 28), onPressed: logic.handleTapFilterButton),
        ),
    ];
  }

  Widget buildBody(BuildContext context) {
    return buildListBody(context);
  }

  Widget buildListBody(BuildContext context) {
    return GetBuilder<L>(
      id: logic.bodyId,
      global: false,
      init: logic,
      builder: (_) => Builder(builder: (context) => Obx(() {
        if (usesNativeList(context)) {
          final mode = styleSetting.pageListMode[state.route] ?? styleSetting.listMode.value;
          return GetBuilder<L>(
            id: logic.loadingStateId,
            global: false,
            init: logic,
            builder: (_) => GetBuilder<L>(
              id: logic.refreshStateId,
              global: false,
              init: logic,
              builder: (_) => NativeGalleryList(logic: logic, mode: mode),
            ),
          );
        }
        return state.galleries.isEmpty && state.loadingState != LoadingState.idle
          ? buildCenterStatusIndicator()
          : NotificationListener<UserScrollNotification>(
              onNotification: logic.onUserScroll,
              child: EHWheelSpeedController(
                controller: state.scrollController,
                child: CustomScrollView(
                  key: state.pageStorageKey,
                  controller: state.scrollController,
                  physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                  scrollBehavior: UIConfig.scrollBehaviourWithScrollBarWithMouse,
                  slivers: <Widget>[
                    const NativeHeaderInset(),
                    buildPullDownIndicator(),
                    buildGalleryCollection(context),
                    buildLoadMoreIndicator(),
                  ],
                ),
              ),
            );
      })),
    );
  }

  Widget buildCenterStatusIndicator() {
    return Center(
      child: GetBuilder<L>(
        id: logic.loadingStateId,
        global: false,
        init: logic,
        builder: (_) => LoadingStateIndicator(
          loadingState: state.loadingState,
          errorTapCallback: () {
            log.info('CenterStatusIndicator errorTapCallback => loadMore');
            logic.loadMore();
          },
          noDataTapCallback: () {
            log.info('CenterStatusIndicator noDataTapCallback => loadMore');
            logic.loadMore();
          },
        ),
      ),
    );
  }

  Widget buildPullDownIndicator() {
    return CupertinoSliverRefreshControl(
      refreshTriggerPullDistance: UIConfig.refreshTriggerPullDistance,
      onRefresh: logic.handlePullDown,
    );
  }

  Widget buildLoadMoreIndicator() {
    return SliverSafeArea(
      top: false,
      left: false,
      right: false,
      sliver: SliverPadding(
        padding: const EdgeInsets.only(top: 16, bottom: 40),
        sliver: SliverToBoxAdapter(
          child: GetBuilder<L>(
            id: logic.loadingStateId,
            global: false,
            init: logic,
            builder: (_) => LoadingStateIndicator(
              loadingState: state.loadingState,
              errorTapCallback: () {
                log.info('LoadMoreIndicator errorTapCallback => loadMore');
                logic.loadMore();
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget buildGalleryCollection(BuildContext context) {
    return Obx(
      () => EHGalleryCollection(
        key: state.galleryCollectionKey,
        context: context,
        galleries: state.galleries,
        listMode: styleSetting.pageListMode[state.route] ?? styleSetting.listMode.value,
        loadingState: state.loadingState,
        handleTapCard: logic.handleTapGalleryCard,
        handleLongPressCard: (gallery, position) => logic.handleLongPressCard(context, gallery, position: position),
        handleSecondaryTapCard: (gallery, position) => logic.handleSecondaryTapCard(context, gallery, position: position),
        handleLoadMore: logic.loadMore,
      ),
    );
  }
}
