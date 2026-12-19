import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/config/ui_config.dart';
import 'package:jhentai/src/pages/search/mobile_v2/search_page_mobile_v2_logic.dart';
import 'package:jhentai/src/pages/search/mobile_v2/search_page_mobile_v2_state.dart';
import 'package:jhentai/src/routes/routes.dart';
import 'package:jhentai/src/setting/preference_setting.dart';
import 'package:jhentai/src/utils/route_util.dart';
import 'package:jhentai/src/utils/uuid_util.dart';

import '../../../setting/style_setting.dart';
import '../../../widget/scroll_body_safe_area.dart';
import '../../../widget/native_glass_rail.dart';
import '../../../utils/native_window_geometry.dart';
import '../../base/base_page.dart';
import '../mixin/search_page_mixin.dart';
import '../mixin/search_page_state_mixin.dart';
import '../quick_search/quick_search_page.dart';

class SearchPageMobileV2 extends BasePage<SearchPageMobileV2Logic, SearchPageMobileV2State>
    with SearchPageMixin<SearchPageMobileV2Logic, SearchPageMobileV2State> {
  final String tag = newUUID();
  final GlobalKey<ScaffoldState> scaffoldKey = GlobalKey();
  SearchPageMobileV2({Key? key}) : super(key: key, showJumpButton: true, showScroll2TopButton: true) {
    logic = Get.put(SearchPageMobileV2Logic(), tag: tag);
    state = logic.state;
  }

  @override
  late final SearchPageMobileV2Logic logic;

  @override
  late final SearchPageMobileV2State state;

  @override
  Widget build(BuildContext context) {
    logic.initializeRoute(ModalRoute.settingsOf(context)?.arguments);
    return GetBuilder<SearchPageMobileV2Logic>(
      global: false,
      init: logic,
      builder: (_) => NativeGlassRail(
        buttons: [
          GlassRailButton('back', 'arrow.left', 'back'.tr, _back, icon: Icons.arrow_back, onLongPress: backFromSearchToHome),
          GlassRailButton(
            'toggle',
            state.bodyType == SearchPageBodyType.galleries ? 'magnifyingglass' : 'photo',
            'search'.tr,
            logic.toggleBodyType,
            icon: state.bodyType == SearchPageBodyType.galleries ? Icons.search : Icons.image_outlined,
          ),
          GlassRailButton('attachment', 'paperclip', 'image'.tr, logic.handleFileSearch, icon: Icons.attach_file),
          GlassRailButton('jump', 'calendar.badge.clock', 'jump'.tr, logic.handleTapJumpButton, icon: Icons.calendar_month),
          GlassRailButton('filter', 'line.3.horizontal.decrease', 'filter'.tr, logic.handleTapFilterButton, icon: Icons.filter_alt_outlined),
          GlassRailButton('more', 'ellipsis', 'quickSearch'.tr, _openQuickSearch, icon: Icons.more_vert),
        ],
        builder: (context, useRail) => SearchEntrance(
          builder: (context, entered) => Obx(() {
            final eligible = usesNativeList(context);
            final native = entered && eligible && state.bodyType == SearchPageBodyType.galleries && state.hasSearched;
            return NativeWindowScaffold(
              scaffoldKey: scaffoldKey,
              appBar: buildAppBar(context, useRail: useRail),
              scrollsUnderHeader: true,
              avoidBodyRight: !native,
              drawerEdgeDragWidth: preferenceSetting.drawerGestureEdgeWidth.value.toDouble(),
              endDrawer: const QuickSearchDrawer(),
              endDrawerEnableOpenDragGesture: preferenceSetting.enableQuickSearchDrawerGesture.isTrue,
              body: ScrollBodySafeArea(
                extendToBottom: styleSetting.isInTabletLayout,
                extendToRight: native,
                child: entered || !eligible
                    ? buildBody(context)
                    : logic.initialSearchPending || state.hasSearched
                        ? const Center(child: CircularProgressIndicator())
                        : const SizedBox.expand(),
              ),
              floatingActionButton: buildFloatingActionButton(),
              resizeToAvoidBottomInset: false,
            );
          }),
        ),
      ),
    );
  }

  void _back() => backRoute(currentRoute: Routes.mobileV2Search);

  void _openQuickSearch() {
    state.searchFieldFocusNode.unfocus();
    scaffoldKey.currentState?.openEndDrawer();
  }

  @override
  AppBar? buildAppBar(BuildContext context, {bool useRail = false}) {
    final geometry = NativeWindowGeometryScope.geometryOf(context);
    final compactHeader = useRail && geometry?.isDuoDevice == true;
    // The cover camera ends at about y=66 in Duo's logical display coordinates.
    // UIKit's public status rectangle does not describe the camera cutout.
    const coverCameraBottom = 66.0;
    return AppBar(
      toolbarHeight: compactHeader ? coverCameraBottom - geometry!.pageTopInset - UIConfig.mobileV2SearchBarHeight : null,
      automaticallyImplyLeading: !useRail,
      automaticallyImplyActions: !useRail,
      leading: useRail
          ? null
          : GestureDetector(
              child: IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: _back,
              ),
              onLongPress: backFromSearchToHome,
            ),
      title: state.totalCount == null ? null : Text(state.totalCount!.toPrintString(), maxLines: 1, overflow: TextOverflow.ellipsis),
      titleSpacing: 0,
      titleTextStyle: Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: compactHeader ? 13 : 16),
      bottom: PreferredSize(child: buildSearchField(), preferredSize: const Size(double.infinity, UIConfig.mobileV2SearchBarHeight)),
      actions: useRail ? null : buildActionButtons(visualDensity: const VisualDensity(horizontal: -4), onMore: _openQuickSearch),
    );
  }

  @override
  Widget buildBody(BuildContext context) {
    return Column(
      children: [
        if (state.bodyType == SearchPageBodyType.suggestionAndHistory)
          GetBuilder<SearchPageMobileV2Logic>(
            id: logic.suggestionBodyId,
            global: false,
            init: logic,
            builder: (_) => state.inputGalleryUrl == null && state.inputGalleryImagePageUrl == null
                ? Expanded(child: buildSuggestionAndHistoryBody(context))
                : Builder(
                    builder: (context) => Padding(
                          padding: NativeHeaderInset.paddingOf(context),
                          child: buildOpenGalleryArea(),
                        )),
          )
        else if (logic.initialSearchPending)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else if (state.hasSearched)
          Expanded(
            child: GetBuilder<SearchPageMobileV2Logic>(
              id: logic.galleryBodyId,
              global: false,
              init: logic,
              builder: (_) => super.buildBody(context),
            ),
          ),
      ],
    );
  }
}

/// Mount history and the UIKit results after the incoming route finishes.
/// Query preparation and the toolbar can run as soon as the route starts.
class SearchEntrance extends StatefulWidget {
  const SearchEntrance({super.key, required this.builder});
  final Widget Function(BuildContext context, bool entered) builder;

  @override
  State<SearchEntrance> createState() => _SearchEntranceState();
}

class _SearchEntranceState extends State<SearchEntrance> {
  ModalRoute<dynamic>? _route;
  Animation<double>? _animation;
  bool _entered = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (identical(_route, route) && (_animation != null || _entered)) return;
    _animation?.removeStatusListener(_animationChanged);
    _route = route;
    _animation = route?.animation;
    _entered = route == null || (_animation?.isCompleted != false && !route.offstage);
    if (!_entered) _animation?.addStatusListener(_animationChanged);
  }

  void _animationChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed || _entered) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _entered || _animation?.isCompleted != true || _route?.offstage == true) return;
      _animation!.removeStatusListener(_animationChanged);
      setState(() => _entered = true);
    });
  }

  @override
  void dispose() {
    _animation?.removeStatusListener(_animationChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _entered);
}
