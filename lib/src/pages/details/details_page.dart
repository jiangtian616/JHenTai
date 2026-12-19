import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:jhentai/src/service/gallery_download/download_path_resolver.dart';
import 'package:flutter/rendering.dart';
import 'dart:math';
import 'dart:io';

import 'package:animate_do/animate_do.dart';
import 'package:collection/collection.dart';
import 'package:extended_image/extended_image.dart' show getNetworkImageData;
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_rating_bar/flutter_rating_bar.dart';
import 'package:get/get.dart';
import 'package:get/get_navigation/src/routes/get_transition_mixin.dart';
import 'package:jhentai/src/config/ui_config.dart';
import 'package:jhentai/src/enum/eh_namespace.dart';
import 'package:jhentai/src/extension/string_extension.dart';
import 'package:jhentai/src/extension/widget_extension.dart';
import 'package:jhentai/src/mixin/scroll_to_top_page_mixin.dart';
import 'package:jhentai/src/model/gallery_image.dart';
import 'package:jhentai/src/model/gallery_tag.dart';
import 'package:jhentai/src/pages/details/comment/eh_comment.dart';
import 'package:jhentai/src/pages/download/download_base_page.dart';
import 'package:jhentai/src/routes/routes.dart';
import 'package:jhentai/src/service/archive_download_service.dart';
import 'package:jhentai/src/utils/uuid_util.dart';
import 'package:jhentai/src/widget/eh_alert_dialog.dart';
import 'package:jhentai/src/widget/eh_gallery_detail_dialog.dart';
import 'package:jhentai/src/widget/eh_image.dart';
import 'package:jhentai/src/widget/eh_tag.dart';
import 'package:jhentai/src/widget/eh_thumbnail.dart';
import 'package:jhentai/src/widget/eh_wheel_speed_controller.dart';
import 'package:jhentai/src/widget/icon_text_button.dart';
import 'package:jhentai/src/widget/keep_alive.dart';
import 'package:jhentai/src/widget/loading_state_indicator.dart';
import 'package:jhentai/src/widget/native_gallery_list.dart' show NativeCoverFlightPlaceholder;

import '../../database/database.dart';
import '../../mixin/scroll_to_top_logic_mixin.dart';
import '../../mixin/scroll_to_top_state_mixin.dart';
import '../../service/gallery_download/gallery_download_service.dart';
import '../../setting/preference_setting.dart';
import '../../setting/style_setting.dart';
import '../../utils/date_util.dart';
import '../../utils/native_window_geometry.dart';
import '../../utils/route_util.dart';
import '../../utils/search_util.dart';
import '../../utils/string_uril.dart';
import '../../widget/eh_gallery_category_tag.dart';
import '../../widget/adaptive_split_view.dart';
import '../../widget/content_swipe_back.dart';
import '../../widget/native_glass_rail.dart';
import '../../widget/native_window_chrome.dart';
import 'detail_presentation.dart';
import 'details_page_logic.dart';
import 'native_detail_content.dart';
import 'details_page_state.dart';

part 'native_soft_detail.dart';

class DetailsPage extends StatelessWidget with Scroll2TopPageMixin {
  final String tag = newUUID();
  final bool enableLocalTitleBlocking;

  late final DetailsPageLogic logic;
  late final DetailsPageState state;

  @override
  Scroll2TopLogicMixin get scroll2TopLogic => logic;

  @override
  Scroll2TopStateMixin get scroll2TopState => state;

  DetailsPage({super.key}) : enableLocalTitleBlocking = true {
    logic = Get.put(DetailsPageLogic(), tag: tag);
    state = logic.state;
  }

  DetailsPage.preview({super.key}) : enableLocalTitleBlocking = false;

  @override
  Widget build(BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      global: false,
      init: logic,
      builder: (_) => enableLocalTitleBlocking
          ? _withMenuActions(context, (context, actions) => NativeGlassRail(
                buttons: railButtons(MaterialLocalizations.of(context).moreButtonTooltip, actions.map((entry) => entry.native).toList()),
                builder: (context, useRail) => _buildScaffold(context, useRail: useRail, actions: actions),
              ))
          : _buildScaffold(context),
    );
  }

  static List<GlassRailButton> railButtons(String moreLabel, List<GlassRailMenuAction> menu) => [
        GlassRailButton('back', 'chevron.left', 'back'.tr, () => backRoute(currentRoute: Routes.details), icon: Icons.arrow_back_ios_new),
        GlassRailButton('detailMore', 'ellipsis', moreLabel, () {}, menu: menu, icon: Icons.more_horiz),
      ];

  static GlassRailMenuAction railShareAction(VoidCallback share) => GlassRailMenuAction('share', 'share'.tr, 'square.and.arrow.up', share, icon: Icons.share);

  Widget _buildScaffold(BuildContext context, {bool useRail = false, List<_DetailMenuAction>? actions}) {
    final window = NativeWindowGeometryScope.controllerOf(context)?.value;
    if (actions != null && !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS &&
        window?.isDuoDevice == true && window?.supportsLiquidGlass == true && styleSetting.dashboardLiquidGlass.value) {
      return _NativeSoftDetail(page: this, useRail: useRail, menu: actions);
    }
    return NativeWindowScaffold(
      appBar: actions == null ? buildAppBar(context) : _galleryAppBar(useRail: useRail, actions: actions),
      body: buildBody(context),
      avoidBodyRight: false,
      scrollsUnderHeader: true,
      floatingActionButton: buildFloatingActionButton(),
    );
  }

  AppBar buildAppBar(BuildContext context) => _galleryAppBar(useRail: false, actions: const []);

  AppBar _galleryAppBar({required bool useRail, required List<_DetailMenuAction> actions}) {
    return AppBar(
      automaticallyImplyLeading: !useRail,
      automaticallyImplyActions: !useRail,
      title: GetBuilder<DetailsPageLogic>(
        id: DetailsPageLogic.galleryId,
        global: false,
        init: logic,
        builder: (_) => Text(
          logic.mainTitleText.breakWord,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
        ),
      ),
      actions: useRail || actions.isEmpty ? null : [
        PopupMenuButton<_DetailMenuAction>(
          itemBuilder: (_) => [
            for (final action in actions)
              PopupMenuItem(value: action, child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [Text(action.native.label), Icon(action.icon, size: 20)],
              )),
          ],
          onSelected: (action) => action.native.onPressed(),
        ),
      ],
    );
  }

  Widget _withMenuActions(BuildContext context, Widget Function(BuildContext context, List<_DetailMenuAction> actions) builder) {
    final share = _DetailMenuAction(Icons.share, railShareAction(logic.shareGallery));
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.detailsId,
      global: false,
      init: logic,
      builder: (logic) {
        return GetBuilder<ArchiveDownloadService>(
          id: '${ArchiveDownloadService.archiveStatusId}::${state.galleryUrl.gid}',
          builder: (_) => GetBuilder<GalleryDownloadService>(
            id: '${galleryDownloadService.galleryDownloadProgressId}::${state.galleryUrl.gid}',
            builder: (_) => Builder(builder: (context) {
              if (state.galleryDetails == null && state.galleryMetadata == null) {
                return builder(context, [share]);
              }
              final containGallery = galleryDownloadService.containGallery(state.galleryUrl.gid);
              final containArchive = archiveDownloadService.containArchive(state.galleryUrl.gid);
              return builder(context, [
                if (state.galleryDetails != null)
                  _DetailMenuAction(Icons.send, GlassRailMenuAction('jump', 'jump'.tr, 'paperplane', logic.handleTapJumpButton)),
                share,
                if (state.galleryDetails != null)
                  _DetailMenuAction(Icons.bookmark_border, GlassRailMenuAction('tag', 'addTag'.tr, 'bookmark', () => logic.handleAddTag(context))),
                if (containGallery || containArchive)
                  _DetailMenuAction(Icons.delete, GlassRailMenuAction('delete', 'delete'.tr, 'trash', () => logic.handleTapDeleteDownload(
                    context,
                    state.galleryUrl.gid,
                    containGallery ? DownloadPageGalleryType.download : DownloadPageGalleryType.archive,
                  ), destructive: true)),
                if (state.galleryDetails?.parentGalleryUrl != null || (state.galleryDetails?.childrenGalleries?.isNotEmpty ?? false))
                  _DetailMenuAction(Icons.history, GlassRailMenuAction('history', 'history'.tr, 'clock.arrow.circlepath', () => logic.handleTapHistoryButton(context))),
                if (state.galleryDetails != null)
                  _DetailMenuAction(Icons.block, GlassRailMenuAction('block', 'blockThisGallery'.tr, 'nosign', logic.blockGallery)),
                _DetailMenuAction(Icons.restore, GlassRailMenuAction('reset', 'resetReadProgress'.tr, 'arrow.counterclockwise', logic.handleResetReadProgress)),
              ]);
            }),
          ),
        );
      },
    );
  }

  double _detailRailWidth(BuildContext context) {
    final geometry = NativeWindowGeometryScope.geometryOf(context);
    if (Theme.of(context).platform != TargetPlatform.iOS || geometry?.isDuoDevice != true || !NativeWindowPane.isTrailing(context)) {
      return 0;
    }
    return styleSetting.dashboardLiquidGlass.value ? geometry!.glassRailContentInset : geometry!.railContentInset;
  }

  double _detailRightMargin(BuildContext context) => _detailRailWidth(context) == 0 ? UIConfig.detailPagePadding : 0;

  Widget buildBody(BuildContext context) {
    final trailingInset = _detailRailWidth(context);
    final rightMargin = _detailRightMargin(context);
    Widget avoidRail(Widget sliver) => trailingInset == 0
        ? sliver
        : SliverPadding(padding: EdgeInsets.only(right: trailingInset), sliver: sliver);
    return NotificationListener<UserScrollNotification>(
      onNotification: logic.onUserScroll,
      child: EHWheelSpeedController(
        controller: state.scrollController,
        child: CustomScrollView(
          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          scrollBehavior: UIConfig.detailScrollBehaviourWithScrollBarWithMouse,
          controller: state.scrollController,
          scrollCacheExtent: const ScrollCacheExtent.pixels(250),
          slivers: [
            const NativeHeaderInset(),
            CupertinoSliverRefreshControl(onRefresh: logic.handleRefresh),
            if (preferenceSetting.showAllGalleryTitles.isTrue) avoidRail(_buildSubTitle(context)),
            avoidRail(buildDetail(context)),
            avoidRail(buildDivider(rightMargin: rightMargin)),
            avoidRail(buildNewVersionHint()),
            buildActions(context),
            avoidRail(buildCopyRightRemovedHint()),
            avoidRail(buildLoadingDetailsIndicator()),
            avoidRail(buildTags(rightMargin: rightMargin)),
            if (preferenceSetting.showComments.isTrue) buildComments(trailingInset: trailingInset),
            avoidRail(buildThumbnails(rightMargin: rightMargin)),
            avoidRail(buildLoadingThumbnailIndicator(context)),
          ],
        ),
      ),
    );
  }

  Widget buildDetail(BuildContext context) {
    return SliverToBoxAdapter(
      child: Container(
        height: UIConfig.detailsPageHeaderHeight,
        margin: EdgeInsets.only(top: 12, left: UIConfig.detailPagePadding, right: _detailRightMargin(context)),
        child: Row(
          children: [
            _buildCover(context),
            const SizedBox(width: 10),
            Expanded(child: _buildInfo(context)),
          ],
        ),
      ),
    );
  }

  Widget _buildCover(BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.galleryId,
      global: false,
      init: logic,
      builder: (_) {
        GalleryImage? cover = state.galleryDetails?.cover ?? state.gallery?.cover ?? state.galleryMetadata?.cover;

        if (cover == null) {
          return Container(
            height: UIConfig.detailsPageCoverHeight,
            width: UIConfig.detailsPageCoverWidth,
            alignment: Alignment.center,
            child: UIConfig.loadingAnimation(context),
          );
        }

        return GestureDetector(
          onTap: () => toRoute(Routes.singleImagePage, arguments: cover),
          child: EHImage(
            galleryImage: cover,
            containerHeight: UIConfig.detailsPageCoverHeight,
            containerWidth: UIConfig.detailsPageCoverWidth,
            borderRadius: BorderRadius.circular(UIConfig.detailsPageCoverBorderRadius),
            heroTag: cover,
            shadows: [
              BoxShadow(
                color: UIConfig.detailPageCoverShadowColor(context),
                blurRadius: 5,
                offset: const Offset(3, 5),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildInfo(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTitle(),
        const SizedBox(height: 4),
        _buildUploader(context),
        const Expanded(child: SizedBox()),
        _buildDataInfo(context),
        const SizedBox(height: 4),
        _buildRatingAndCategory(context),
      ],
    );
  }

  Widget _buildTitle() {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.galleryId,
      global: false,
      init: logic,
      builder: (_) {
        return SelectableText(
          logic.mainTitleText,
          minLines: 1,
          maxLines: 5,
          style: const TextStyle(
            fontSize: UIConfig.detailsPageTitleTextSize,
            letterSpacing: UIConfig.detailsPageTitleLetterSpacing,
            height: UIConfig.detailsPageTitleTextHeight,
          ),
          contextMenuBuilder: (BuildContext context, EditableTextState editableTextState) {
            AdaptiveTextSelectionToolbar toolbar = AdaptiveTextSelectionToolbar.buttonItems(
              buttonItems: editableTextState.contextMenuButtonItems,
              anchors: editableTextState.contextMenuAnchors,
            );

            _appendTitleContextMenuItems(toolbar, editableTextState);

            return toolbar;
          },
        ).enableMouseDrag(withScrollBar: false);
      },
    );
  }

  Widget _buildSubTitle(BuildContext context) {
    return SliverToBoxAdapter(
      child: Container(
        height: 28,
        padding: EdgeInsets.only(left: UIConfig.detailPagePadding, right: _detailRightMargin(context)),
        alignment: Alignment.centerLeft,
        child: GetBuilder<DetailsPageLogic>(
          id: DetailsPageLogic.detailsId,
          global: false,
          init: logic,
          builder: (_) {
            if (state.galleryDetails == null && state.galleryMetadata == null) {
              return const AnimatedSwitcher(duration: Duration(milliseconds: UIConfig.detailsPageAnimationDuration), child: SizedBox());
            }

            String? subTitle;
            if (state.galleryDetails?.japaneseTitle != null && state.galleryDetails!.japaneseTitle! != logic.mainTitleText) {
              subTitle = state.galleryDetails!.japaneseTitle;
            } else if (state.galleryDetails?.rawTitle != null && state.galleryDetails!.rawTitle != logic.mainTitleText) {
              subTitle = state.galleryDetails!.rawTitle;
            } else if (state.galleryMetadata?.title != null && state.galleryMetadata!.title != logic.mainTitleText) {
              subTitle = state.galleryMetadata!.title;
            } else if (state.galleryMetadata?.japaneseTitle != null && state.galleryMetadata!.japaneseTitle != logic.mainTitleText) {
              subTitle = state.galleryMetadata!.japaneseTitle;
            }

            if (subTitle == null) {
              return const AnimatedSwitcher(duration: Duration(milliseconds: UIConfig.detailsPageAnimationDuration), child: SizedBox());
            }

            return AnimatedSwitcher(
              duration: const Duration(milliseconds: UIConfig.detailsPageAnimationDuration),
              child: SelectableText(
                subTitle,
                minLines: 1,
                maxLines: 2,
                style: UIConfig.detailsPageSubTitleTextStyle(context),
                contextMenuBuilder: (BuildContext context, EditableTextState editableTextState) {
                  AdaptiveTextSelectionToolbar toolbar = AdaptiveTextSelectionToolbar.buttonItems(
                    buttonItems: editableTextState.contextMenuButtonItems,
                    anchors: editableTextState.contextMenuAnchors,
                  );

                  _appendTitleContextMenuItems(toolbar, editableTextState);

                  return toolbar;
                },
              ),
            );
          },
        ),
      ),
    );
  }

  void _appendTitleContextMenuItems(
    AdaptiveTextSelectionToolbar toolbar,
    EditableTextState editableTextState,
  ) {
    TextEditingValue editingValue = editableTextState.currentTextEditingValue;
    if (editingValue.selection.isCollapsed) {
      return;
    }

    String rawSelectedText = editingValue.selection.textInside(editingValue.text);
    toolbar.buttonItems?.add(
      ContextMenuButtonItem(
        label: 'search'.tr,
        onPressed: () {
          ContextMenuController.removeAny();
          newSearch(keyword: rawSelectedText, forceNewRoute: true);
        },
      ),
    );

    String selectedText = rawSelectedText.trim();
    if (!enableLocalTitleBlocking || selectedText.isEmpty) {
      return;
    }

    toolbar.buttonItems?.add(
      ContextMenuButtonItem(
        label: 'blockTitleLocally'.tr,
        onPressed: () {
          ContextMenuController.removeAny();
          logic.blockTitle(selectedText);
        },
      ),
    );
  }

  Widget _buildUploader(BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.uploaderId,
      global: false,
      init: logic,
      builder: (_) {
        return GestureDetector(
          onLongPress: isEmptyOrNull(logic.uploader)
              ? null
              : () async {
                  bool? result = await showDialog(context: context, builder: (_) => EHDialog(title: 'blockUploaderLocally'.tr + '?'));
                  if (result == true) {
                    logic.blockUploader(logic.uploader);
                  }
                },
          child: SelectableText(
            logic.uploader,
            style: TextStyle(fontSize: UIConfig.detailsPageUploaderTextSize, color: UIConfig.detailsPageUploaderTextColor(context)),
            onTap: logic.searchUploader,
            contextMenuBuilder: (BuildContext context, EditableTextState editableTextState) {
              AdaptiveTextSelectionToolbar toolbar = AdaptiveTextSelectionToolbar.editableText(
                editableTextState: editableTextState,
              );

              toolbar.buttonItems?.add(
                ContextMenuButtonItem(
                  label: 'blockUploaderLocally'.tr,
                  onPressed: () {
                    ContextMenuController.removeAny();
                    logic.blockUploader(logic.uploader);
                  },
                ),
              );

              return toolbar;
            },
          ),
        );
      },
    );
  }

  Widget _buildDataInfo(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (state.galleryDetails != null) {
          Get.dialog(EHGalleryDetailDialog(galleryDetail: state.galleryDetails!));
        }
      },
      child: styleSetting.isInMobileLayout ? _buildInfoInThreeRows(context) : _buildInfoInTwoRows(),
    );
  }

  Widget _buildInfoInTwoRows() {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double iconSize = 10 + constraints.maxWidth / 120;
        final double textSize = 6 + constraints.maxWidth / 120;
        final double space = 4 / 3 + constraints.maxWidth / 300;

        return DefaultTextStyle(
          style: DefaultTextStyle.of(context).style.copyWith(fontSize: textSize),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(flex: 9, child: _buildLanguage(iconSize, space, context)),
                  Expanded(flex: 7, child: _buildFavoriteCount(iconSize, space, context)),
                  Expanded(flex: 10, child: _buildSize(iconSize, space, context)),
                ],
              ),
              SizedBox(height: space),
              Row(
                children: [
                  Expanded(flex: 9, child: _buildPageCount(iconSize, space, context)),
                  Expanded(flex: 7, child: _buildRatingCount(iconSize, space, context)),
                  Expanded(flex: 10, child: _buildPublishTime(iconSize, space, context)),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildInfoInThreeRows(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          flex: 1,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildLanguage(UIConfig.detailsPageInfoIconSize, 2, context),
              const SizedBox(height: 2),
              _buildRatingCount(UIConfig.detailsPageInfoIconSize, 2, context),
              const SizedBox(height: 2),
              _buildPageCount(UIConfig.detailsPageInfoIconSize, 2, context),
            ],
          ),
        ),
        Expanded(
          flex: 1,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildSize(UIConfig.detailsPageInfoIconSize, 2, context),
              const SizedBox(height: 2),
              _buildFavoriteCount(UIConfig.detailsPageInfoIconSize, 2, context),
              const SizedBox(height: 2),
              _buildPublishTime(UIConfig.detailsPageInfoIconSize, 2, context),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLanguage(double iconSize, double space, BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.languageId,
      global: false,
      init: logic,
      builder: (_) {
        String language;
        if (state.galleryDetails != null) {
          language = state.galleryDetails!.language.capitalizeFirst!;
        } else if (state.gallery?.language != null) {
          language = state.gallery!.language!.capitalizeFirst!;
        } else if (state.gallery?.tags.isNotEmpty ?? false) {
          language = 'Japanese';
        } else if (state.galleryMetadata?.language != null) {
          language = state.galleryMetadata!.language.capitalizeFirst!;
        } else {
          language = '...';
        }

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.language, size: iconSize, color: UIConfig.detailsPageIconColor(context)),
            SizedBox(width: space),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: UIConfig.detailsPageAnimationDuration),
              child: Text(
                language,
                key: ValueKey(language),
                style: const TextStyle(fontSize: UIConfig.detailsPageInfoTextSize),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildFavoriteCount(double iconSize, double space, BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.detailsId,
      global: false,
      init: logic,
      builder: (_) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.favorite, size: iconSize, color: UIConfig.detailsPageIconColor(context)),
          SizedBox(width: space),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: UIConfig.detailsPageAnimationDuration),
            child: Text(
              state.galleryDetails?.favoriteCount.toString() ?? '...',
              key: ValueKey(state.galleryDetails?.favoriteCount.toString() ?? '...'),
              style: const TextStyle(fontSize: UIConfig.detailsPageInfoTextSize),
            ),
          )
        ],
      ),
    );
  }

  Widget _buildSize(double iconSize, double space, BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.detailsId,
      global: false,
      init: logic,
      builder: (_) {
        String size = state.galleryDetails?.size ?? state.galleryMetadata?.size ?? '...';

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.archive, size: iconSize, color: UIConfig.detailsPageIconColor(context)),
            SizedBox(width: space),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: UIConfig.detailsPageAnimationDuration),
              child: Text(
                size,
                key: ValueKey(size),
                style: const TextStyle(fontSize: UIConfig.detailsPageInfoTextSize),
              ),
            )
          ],
        );
      },
    );
  }

  Widget _buildPageCount(double iconSize, double space, BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.pageCountId,
      global: false,
      init: logic,
      builder: (_) {
        String pageCount = state.galleryDetails?.pageCount.toString() ??
            state.gallery?.pageCount?.toString() ??
            state.galleryMetadata?.pageCount.toString() ??
            '...';

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.collections, size: iconSize, color: UIConfig.detailsPageIconColor(context)),
            SizedBox(width: space),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: UIConfig.detailsPageAnimationDuration),
              child: Text(
                pageCount,
                key: ValueKey(pageCount),
                style: const TextStyle(fontSize: UIConfig.detailsPageInfoTextSize),
              ),
            )
          ],
        );
      },
    );
  }

  Widget _buildRatingCount(double iconSize, double space, BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.detailsId,
      global: false,
      init: logic,
      builder: (_) {
        String ratingCount = state.galleryDetails?.ratingCount.toString() ?? '...';

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.star, size: iconSize, color: UIConfig.detailsPageIconColor(context)),
            SizedBox(width: space),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: UIConfig.detailsPageAnimationDuration),
              child: Text(
                ratingCount,
                key: ValueKey(ratingCount),
                style: const TextStyle(fontSize: UIConfig.detailsPageInfoTextSize),
              ),
            )
          ],
        );
      },
    );
  }

  Widget _buildPublishTime(double iconSize, double space, BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.galleryId,
      global: false,
      init: logic,
      builder: (_) {
        String? publishTime = state.galleryDetails != null
            ? state.galleryDetails!.publishTime
            : state.gallery != null
                ? state.gallery!.publishTime
                : state.galleryMetadata?.publishTime;
        if (publishTime != null && preferenceSetting.showUtcTime.isFalse) {
          publishTime = DateUtil.transformUtc2LocalTimeString(publishTime);
        }
        publishTime ??= '...';

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_upload, size: iconSize, color: UIConfig.detailsPageIconColor(context)),
            SizedBox(width: space),
            Flexible(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: UIConfig.detailsPageAnimationDuration),
                child: Text(
                  publishTime,
                  key: ValueKey(publishTime),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: UIConfig.detailsPageInfoTextSize),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildRatingAndCategory(BuildContext context) {
    return Row(
      children: [
        _buildRatingBar(context),
        _buildRealRating(),
        const SizedBox(height: 1),
        const Expanded(child: SizedBox()),
        _buildCategory(),
      ],
    );
  }

  Widget _buildRatingBar(BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.ratingId,
      global: false,
      init: logic,
      builder: (_) {
        bool hasRated = state.galleryDetails?.hasRated ?? state.gallery?.hasRated ?? false;
        double? rating = state.galleryDetails?.rating ?? state.gallery?.rating ?? state.galleryMetadata?.rating;

        return AnimatedSwitcher(
          duration: const Duration(milliseconds: UIConfig.detailsPageAnimationDuration),
          child: rating == null
              ? RatingBar.builder(
                  unratedColor: UIConfig.galleryRatingStarUnRatedColor(context),
                  initialRating: 0,
                  itemCount: 5,
                  allowHalfRating: true,
                  itemSize: 16,
                  ignoreGestures: true,
                  itemBuilder: (context, index) => const Icon(Icons.star),
                  onRatingUpdate: (_) {},
                )
              : KeyedSubtree(
                  child: RatingBar.builder(
                    unratedColor: UIConfig.galleryRatingStarUnRatedColor(context),
                    initialRating: rating,
                    itemCount: 5,
                    allowHalfRating: true,
                    itemSize: 16,
                    ignoreGestures: true,
                    itemBuilder: (context, index) => Icon(
                      Icons.star,
                      color: hasRated ? UIConfig.galleryRatingStarRatedColor(context) : UIConfig.galleryRatingStarColor,
                    ),
                    onRatingUpdate: (_) {},
                  ),
                ),
        );
      },
    );
  }

  Widget _buildRealRating() {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.detailsId,
      global: false,
      init: logic,
      builder: (_) {
        String realRating = state.galleryDetails?.realRating.toString() ?? state.galleryMetadata?.rating.toString() ?? '...';

        return AnimatedSwitcher(
          duration: const Duration(milliseconds: UIConfig.detailsPageAnimationDuration),
          child: Text(
            realRating,
            key: Key(realRating),
            style: const TextStyle(fontSize: UIConfig.detailsPageRatingTextSize),
          ),
        );
      },
    );
  }

  Widget _buildCategory() {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.galleryId,
      global: false,
      init: logic,
      builder: (_) {
        String? category = state.galleryDetails?.category ?? state.gallery?.category ?? state.galleryMetadata?.category;

        return AnimatedSwitcher(
          duration: const Duration(milliseconds: UIConfig.detailsPageAnimationDuration),
          child: category == null
              ? const EHGalleryCategoryTag(
                  enabled: false,
                  category: '               ',
                  padding: EdgeInsets.only(top: 2, bottom: 4, left: 4, right: 4),
                  textStyle:
                      TextStyle(fontSize: UIConfig.detailsPageRatingTextSize, color: UIConfig.galleryCategoryTagTextColor, height: 1),
                  borderRadius: 3,
                )
              : EHGalleryCategoryTag(
                  category: category,
                  padding: const EdgeInsets.only(top: 2, bottom: 4, left: 4, right: 4),
                  textStyle:
                      const TextStyle(fontSize: UIConfig.detailsPageRatingTextSize, color: UIConfig.galleryCategoryTagTextColor, height: 1),
                  borderRadius: 3,
                ),
        );
      },
    );
  }

  Widget buildDivider({double rightMargin = UIConfig.detailPagePadding}) {
    return SliverPadding(
      padding: EdgeInsets.only(top: 16, left: UIConfig.detailPagePadding, right: rightMargin),
      sliver: const SliverToBoxAdapter(child: Divider(height: 1)),
    );
  }

  Widget buildNewVersionHint() {
    return SliverToBoxAdapter(
      child: GetBuilder<DetailsPageLogic>(
        id: DetailsPageLogic.detailsId,
        global: false,
        init: logic,
        builder: (_) {
          if (state.galleryDetails?.newVersionGalleryUrl == null) {
            return const SizedBox();
          }

          return Container(
            height: UIConfig.detailsPageNewVersionHintHeight,
            margin: const EdgeInsets.only(top: 12),
            child: FadeIn(
              child: TextButton(
                child: Text('thisGalleryHasANewVersion'.tr),
                onPressed: () => toRoute(
                  Routes.details,
                  arguments: DetailsPageArgument(galleryUrl: state.galleryDetails!.newVersionGalleryUrl!),
                  offAllBefore: false,
                  preventDuplicates: false,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget buildActions(BuildContext context) {
    final trailingInset = _detailRailWidth(context);
    const leading = UIConfig.detailPagePadding;
    final trailing = trailingInset == 0 ? UIConfig.detailPagePadding : trailingInset;
    return SliverToBoxAdapter(
      child: Container(
        height: UIConfig.detailsPageActionsHeight,
        margin: const EdgeInsets.only(top: 20, bottom: 16),
        child: LayoutBuilder(
          builder: (_, BoxConstraints constraints) => ContentSwipeBackExclusion(child: ListView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            itemExtent: max(UIConfig.detailsPageActionExtent, (constraints.maxWidth - leading - trailing) / 8),
            padding: EdgeInsets.only(left: leading, right: trailing),
            children: [
              _buildReadButton(context),
              _buildDownloadButton(context),
              _buildFavoriteButton(context),
              _buildRatingButton(context),
              _buildArchiveButton(context),
              _buildHHButton(context),
              _buildSimilarButton(context),
              _buildTorrentButton(context),
              // _buildStatisticButton(context),
            ],
          ).enableMouseDrag(withScrollBar: false)),
        ),
      ),
    );
  }

  Widget _buildReadButton(BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.pageCountId,
      global: false,
      init: logic,
      builder: (_) {
        return GetBuilder<DetailsPageLogic>(
          id: DetailsPageLogic.readButtonId,
          global: false,
          init: logic,
          builder: (_) {
            Future<int> future = logic.getReadIndexRecord();
            return FutureBuilder(
              future: future,
              initialData: 0,
              builder: (_, AsyncSnapshot<int> snapshot) {
                final control = GalleryDetailPresentation(logic, readIndex: snapshot.data ?? 0).control(GalleryDetailAction.read);
                final disabled = !control.enabled;

                return IconTextButton(
                  width: UIConfig.detailsPageActionExtent,
                  icon: Icon(
                    control.icon,
                    color: disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionIconColor(context),
                  ),
                  text: Text(
                    control.title,
                    style: TextStyle(
                      fontSize: UIConfig.detailsPageActionTextSize,
                      color: disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionTextColor(context),
                      height: 1,
                    ),
                  ),
                  onPressed: disabled ? null : logic.goToReadPage,
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildDownloadButton(BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.pageCountId,
      global: false,
      init: logic,
      builder: (_) {
        return GetBuilder<GalleryDownloadService>(
          id: '${galleryDownloadService.galleryDownloadProgressId}::${state.galleryUrl.gid}',
          builder: (_) {
            final presentation = GalleryDetailPresentation(logic);
            final control = presentation.control(GalleryDetailAction.download);
            final disabled = !control.enabled;
            final color = switch (control.icon) {
              Icons.auto_awesome => UIConfig.alertColor(context),
              Icons.done || Icons.pause_circle_outline || Icons.play_circle_outline => UIConfig.resumePauseButtonColor(context),
              _ => disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionIconColor(context),
            };

            return IconTextButton(
              width: UIConfig.detailsPageActionExtent,
              icon: Icon(control.icon, color: color),
              text: Text(
                control.title,
                style: TextStyle(
                  fontSize: UIConfig.detailsPageActionTextSize,
                  color: disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionTextColor(context),
                  height: 1,
                ),
              ),
              onPressed: disabled ? null : logic.handleTapDownload,
              onLongPress: () => toRoute(Routes.download),
              onSecondaryTap: () => toRoute(Routes.download),
            );
          },
        );
      },
    );
  }

  Widget _buildFavoriteButton(BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.favoriteId,
      global: false,
      init: logic,
      builder: (_) {
        final presentation = GalleryDetailPresentation(logic);
        final control = presentation.control(GalleryDetailAction.favorite);
        final disabled = !control.enabled;
        final favoriteTagIndex = presentation.favoriteIndex;

        return LoadingStateIndicator(
          loadingState: state.favoriteState,
          idleWidgetBuilder: () => IconTextButton(
            width: UIConfig.detailsPageActionExtent,
            icon: Icon(
              control.icon,
              color: disabled
                  ? UIConfig.detailsPageActionDisabledIconColor(context)
                  : favoriteTagIndex != null
                      ? UIConfig.favoriteTagColor[favoriteTagIndex]
                      : UIConfig.detailsPageActionIconColor(context),
            ),
            text: Text(
              control.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: UIConfig.detailsPageActionTextSize,
                color: disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionTextColor(context),
                height: 1,
              ),
            ),
            onPressed: disabled ? null : () => logic.handleTapFavorite(useDefault: preferenceSetting.enableDefaultFavorite.isTrue),
            onLongPress:
                disabled || !control.longPress ? null : () => logic.handleTapFavorite(useDefault: false),
            onSecondaryTap:
                disabled || !control.longPress ? null : () => logic.handleTapFavorite(useDefault: false),
          ),
          errorWidgetSameWithIdle: true,
        );
      },
    );
  }

  Widget _buildRatingButton(BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.ratingId,
      global: false,
      init: logic,
      builder: (_) {
        final presentation = GalleryDetailPresentation(logic);
        final control = presentation.control(GalleryDetailAction.rating);
        final disabled = !control.enabled;

        return LoadingStateIndicator(
          loadingState: state.ratingState,
          idleWidgetBuilder: () => IconTextButton(
            width: UIConfig.detailsPageActionExtent,
            icon: Icon(
              control.icon,
              color: disabled
                  ? UIConfig.detailsPageActionDisabledIconColor(context)
                  : presentation.hasRated
                      ? UIConfig.alertColor(context)
                      : UIConfig.detailsPageActionIconColor(context),
            ),
            text: Text(
              control.title,
              style: TextStyle(
                fontSize: UIConfig.detailsPageActionTextSize,
                color: disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionTextColor(context),
                height: 1,
              ),
            ),
            onPressed: disabled ? null : logic.handleTapRating,
          ),
          errorWidgetSameWithIdle: true,
        );
      },
    );
  }

  Widget _buildArchiveButton(BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.detailsId,
      global: false,
      init: logic,
      builder: (_) {
        return GetBuilder<ArchiveDownloadService>(
          id: '${ArchiveDownloadService.archiveStatusId}::${state.galleryUrl.gid}',
          builder: (_) {
            final control = GalleryDetailPresentation(logic).control(GalleryDetailAction.archive);
            final disabled = !control.enabled;
            final color = switch (control.icon) {
              Icons.lock_open => UIConfig.alertColor(context),
              Icons.archive => disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionIconColor(context),
              _ => UIConfig.resumePauseButtonColor(context),
            };

            return IconTextButton(
              width: UIConfig.detailsPageActionExtent,
              icon: Icon(control.icon, color: color),
              text: Text(
                control.title,
                style: TextStyle(
                  fontSize: UIConfig.detailsPageActionTextSize,
                  color: disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionTextColor(context),
                  height: 1,
                ),
              ),
              onPressed: disabled ? null : () => logic.handleTapArchive(context),
              onLongPress: () => toRoute(Routes.download),
              onSecondaryTap: () => toRoute(Routes.download),
            );
          },
        );
      },
    );
  }

  Widget _buildHHButton(BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.detailsId,
      global: false,
      init: logic,
      builder: (_) {
        final control = GalleryDetailPresentation(logic).control(GalleryDetailAction.hh);
        final disabled = !control.enabled;

        return IconTextButton(
          width: UIConfig.detailsPageActionExtent,
          icon: Icon(control.icon,
              color: disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionIconColor(context)),
          text: Text(
            control.title,
            style: TextStyle(
              fontSize: UIConfig.detailsPageActionTextSize,
              color: disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionTextColor(context),
              height: 1,
            ),
          ),
          onPressed: disabled ? null : logic.handleTapHH,
        );
      },
    );
  }

  Widget _buildSimilarButton(BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.detailsId,
      global: false,
      init: logic,
      builder: (_) {
        final control = GalleryDetailPresentation(logic).control(GalleryDetailAction.similar);
        final disabled = !control.enabled;

        return IconTextButton(
          width: UIConfig.detailsPageActionExtent,
          icon: Icon(control.icon,
              color: disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionIconColor(context)),
          text: Text(
            control.title,
            style: TextStyle(
              fontSize: UIConfig.detailsPageActionTextSize,
              color: disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionTextColor(context),
              height: 1,
            ),
          ),
          onPressed: disabled ? null : logic.searchSimilar,
        );
      },
    );
  }

  Widget _buildTorrentButton(BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.detailsId,
      global: false,
      init: logic,
      builder: (_) {
        final control = GalleryDetailPresentation(logic).control(GalleryDetailAction.torrent);
        final disabled = !control.enabled;

        return IconTextButton(
          width: UIConfig.detailsPageActionExtent,
          icon: Icon(control.icon,
              color: disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionIconColor(context)),
          text: Text(
            control.title,
            style: TextStyle(
              fontSize: UIConfig.detailsPageActionTextSize,
              color: disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionTextColor(context),
              height: 1,
            ),
          ),
          onPressed: disabled ? null : logic.handleTapTorrent,
        );
      },
    );
  }

  Widget _buildStatisticButton(BuildContext context) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.detailsId,
      global: false,
      init: logic,
      builder: (_) {
        bool disabled = state.galleryDetails == null;

        return IconTextButton(
          width: UIConfig.detailsPageActionExtent,
          icon: Icon(Icons.analytics,
              color: disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionIconColor(context)),
          text: Text(
            'statistic'.tr,
            style: TextStyle(
              fontSize: UIConfig.detailsPageActionTextSize,
              color: disabled ? UIConfig.detailsPageActionDisabledIconColor(context) : UIConfig.detailsPageActionTextColor(context),
              height: 1,
            ),
          ),
          onPressed: state.galleryDetails == null ? null : logic.handleTapStatistic,
        );
      },
    );
  }

  Widget buildLoadingDetailsIndicator() {
    return SliverToBoxAdapter(
      child: GetBuilder<DetailsPageLogic>(
        id: DetailsPageLogic.loadingStateId,
        global: false,
        init: logic,
        builder: (_) => LoadingStateIndicator(
          indicatorRadius: 16,
          idleWidgetBuilder: () => const SizedBox(),
          loadingState: state.loadingState,
          errorTapCallback: () => logic.getDetails(useCacheIfAvailable: false),
        ),
      ),
    );
  }

  Widget buildCopyRightRemovedHint() {
    return SliverToBoxAdapter(
      child: GetBuilder<DetailsPageLogic>(
        id: DetailsPageLogic.metadataId,
        global: false,
        init: logic,
        builder: (_) {
          if (state.galleryMetadata == null || state.copyRighter == null) {
            return const SizedBox();
          }
          return Container(
            height: UIConfig.detailsPageCopyRightRemovedHintHeight,
            alignment: Alignment.center,
            child: Text(state.copyRighter!, style: const TextStyle(fontSize: UIConfig.detailsPageCopyRightRemovedHintTextSize)),
          ).fadeIn().marginSymmetric(horizontal: UIConfig.detailPagePadding);
        },
      ),
    );
  }

  Widget buildTags({double rightMargin = UIConfig.detailPagePadding}) {
    return SliverToBoxAdapter(
      child: GetBuilder<DetailsPageLogic>(
        id: DetailsPageLogic.detailsId,
        global: false,
        init: logic,
        builder: (_) {
          if (state.galleryDetails?.tags.isEmpty ?? true) {
            return const SizedBox();
          }

          return Column(
            children: state.galleryDetails!.tags.entries
                .map(
                  (entry) => Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildCategoryTag(entry.key),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Wrap(
                          spacing: 5,
                          runSpacing: 5,
                          children: _buildSubTags(entry.value),
                        ),
                      ),
                    ],
                  ).marginOnly(top: 10),
                )
                .toList(),
          ).fadeIn().marginOnly(left: UIConfig.detailPagePadding, right: rightMargin);
        },
      ),
    );
  }

  Widget _buildCategoryTag(String category) {
    return EHTag(
      tag: GalleryTag(
        tagData: TagData(
          namespace: 'rows',
          key: category,
          tagName: preferenceSetting.enableTagZHTranslation.isTrue ? EHNamespace.findNameSpaceFromDescOrAbbr(category)?.chineseDesc : null,
        ),
      ),
      addNameSpaceColor: true,
    );
  }

  List<Widget> _buildSubTags(List<GalleryTag> tags) {
    return tags
        .map(
          (tag) => EHTag(
            tag: tag,
            onTap: (tag) => newSearch(keyword: '${tag.tagData.namespace}:"${tag.tagData.key}\$"', forceNewRoute: true),
            onSecondaryTap: logic.showTagDialog,
            onLongPress: logic.showTagDialog,
            showTagStatus: preferenceSetting.showGalleryTagVoteStatus.isTrue,
          ),
        )
        .toList();
  }

  Widget buildComments({double trailingInset = 0}) {
    const leading = UIConfig.detailPagePadding;
    final trailing = trailingInset == 0 ? UIConfig.detailPagePadding : trailingInset;
    return SliverToBoxAdapter(
      child: GetBuilder<DetailsPageLogic>(
        id: DetailsPageLogic.detailsId,
        global: false,
        init: logic,
        builder: (_) {
          if (state.galleryDetails == null) {
            return const SizedBox();
          }

          bool disableButtons = state.galleryDetails!.comments.any((comment) => comment.fromMe);

          return Column(
            children: [
              SizedBox(
                height: UIConfig.detailsPageCommentIndicatorHeight,
                child: Padding(
                  padding: EdgeInsets.only(left: leading, right: trailing),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => toRoute(Routes.comment, arguments: state.galleryDetails!.comments),
                      child: Text(state.galleryDetails!.comments.isEmpty ? 'noComments'.tr : 'allComments'.tr),
                    ),
                  ),
                ),
              ),
              if (state.galleryDetails!.comments.isNotEmpty)
                GestureDetector(
                  onTap: () => toRoute(Routes.comment, arguments: state.galleryDetails!.comments),
                  child: SizedBox(
                    height: UIConfig.detailsPageCommentsRegionHeight,
                    child: ContentSwipeBackExclusion(child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: EdgeInsets.only(left: leading, right: trailing),
                      physics: const BouncingScrollPhysics(),
                      itemExtent: UIConfig.detailsPageCommentsWidth,
                      itemCount: state.galleryDetails!.comments.length,
                      itemBuilder: (BuildContext context, int index) => EHComment(
                        key: ValueKey(state.galleryDetails!.comments[index].score),
                        comment: state.galleryDetails!.comments[index],
                        inDetailPage: true,
                        disableButtons: disableButtons,
                        onVoted: (bool isVotingUp, String score) =>
                            logic.onCommentVoted(state.galleryDetails!.comments[index], isVotingUp, score),
                        onBlockUser: () => logic.blockUser(state.galleryDetails!.comments[index]),
                      ),
                    ).enableMouseDrag(withScrollBar: false)),
                  ),
                ),
            ],
          ).fadeIn();
        },
      ),
    );
  }

  Widget buildThumbnails({double rightMargin = UIConfig.detailPagePadding}) {
    return GetBuilder<DetailsPageLogic>(
      id: DetailsPageLogic.detailsId,
      global: false,
      init: logic,
      builder: (_) => GetBuilder<DetailsPageLogic>(
        id: DetailsPageLogic.thumbnailsId,
        global: false,
        init: logic,
        builder: (_) => SliverPadding(
          padding: EdgeInsets.only(top: 36, left: UIConfig.detailPagePadding, right: rightMargin),
          sliver: state.galleryDetails == null
              ? const SliverToBoxAdapter()
              : SliverGrid(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      if (index == state.galleryDetails!.thumbnails.length - 1 && state.loadingThumbnailsState == LoadingState.idle) {
                        SchedulerBinding.instance.addPostFrameCallback((_) {
                          logic.loadMoreThumbnails();
                        });
                      }

                      GalleryImage? downloadedImage = galleryDownloadService.galleryDownloadInfos[state.galleryUrl.gid]?.imageAtSync(index);

                      return Column(
                        children: [
                          Expanded(
                            child: Center(
                              child: GestureDetector(
                                onTap: () => logic.goToReadPage(index),
                                child: LayoutBuilder(
                                  builder: (_, constraints) => downloadedImage?.downloadStatus == DownloadStatus.downloaded
                                      ? EHImage(
                                          galleryImage: downloadedImage!,
                                          containerHeight: constraints.maxHeight,
                                          containerWidth: constraints.maxWidth,
                                          borderRadius: BorderRadius.circular(8),
                                          maxBytes: 128 * 1024,
                                          disableAnimation: true,
                                        )
                                      : EHThumbnail(
                                          thumbnail: state.galleryDetails!.thumbnails[index],
                                          containerHeight: constraints.maxHeight,
                                          containerWidth: constraints.maxWidth,
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text((index + 1).toString(), style: TextStyle(color: UIConfig.detailsPageThumbnailIndexColor(context))),
                        ],
                      );
                    },
                    childCount: state.galleryDetails?.thumbnails.length ?? 0,
                  ),
                  gridDelegate: styleSetting.crossAxisCountInDetailPage.value == null
                      ? const SliverGridDelegateWithMaxCrossAxisExtent(
                          mainAxisExtent: UIConfig.detailsPageThumbnailHeight,
                          maxCrossAxisExtent: UIConfig.detailsPageThumbnailWidth,
                          mainAxisSpacing: 20,
                          crossAxisSpacing: 5,
                        )
                      : SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: styleSetting.crossAxisCountInDetailPage.value!,
                          mainAxisSpacing: 20,
                          crossAxisSpacing: 5,
                          childAspectRatio: UIConfig.detailsPageGridViewCardAspectRatio,
                        ),
                ),
        ),
      ),
    );
  }

  Widget buildLoadingThumbnailIndicator(BuildContext context) {
    return SliverToBoxAdapter(
      child: GetBuilder<DetailsPageLogic>(
        id: DetailsPageLogic.detailsId,
        global: false,
        init: logic,
        builder: (_) {
          if (state.galleryDetails == null) {
            return const SizedBox();
          }

          return GetBuilder<DetailsPageLogic>(
            id: DetailsPageLogic.loadingThumbnailsStateId,
            global: false,
            init: logic,
            builder: (_) => LoadingStateIndicator(
              loadingState: state.loadingThumbnailsState,
              errorTapCallback: logic.loadMoreThumbnails,
            ),
          ).marginOnly(bottom: 200, top: 20);
        },
      ),
    );
  }
}

class _DetailMenuAction {
  const _DetailMenuAction(this.icon, this.native);
  final IconData icon;
  final GlassRailMenuAction native;
}
