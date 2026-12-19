import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../config/ui_config.dart';
import '../../enum/eh_namespace.dart';
import '../../model/gallery_image.dart';
import '../../model/gallery_tag.dart';
import '../../setting/preference_setting.dart';
import '../../setting/style_setting.dart';
import '../../utils/date_util.dart';
import '../../widget/loading_state_indicator.dart';
import '../../widget/native_glass_rail.dart';
import 'comment/native_comment_text.dart';
import 'detail_presentation.dart';

/// Encodes the shared detail presentation for the UIKit surface, independently
/// of whether it is hosted inside a Flutter page or in the native navigator.
class NativeDetailContent {
  NativeDetailContent(
    GalleryDetailPresentation presentation, {
    required bool compact,
    Set<GalleryDetailAction>? interactiveActions,
    Set<GalleryDetailAction>? longPressActions,
    bool tagContextMenu = true,
    bool showMetadataButton = true,
    bool includeCommentActions = false,
  }) {
    final logic = presentation.logic;
    final state = presentation.state;
    final detail = state.galleryDetails;
    final metadata = state.galleryMetadata;
    final summary = state.gallery;
    final cover = presentation.cover;
    final title = logic.mainTitleText;
    final alternateTitle = detail?.japaneseTitle == title ? detail?.rawTitle : detail?.japaneseTitle;
    final category = detail?.category ?? summary?.category ?? metadata?.category;
    final comments = preferenceSetting.showComments.isTrue ? detail?.comments : null;

    if (cover != null) {
      images['cover'] = cover;
    }
    final thumbs = <Map<String, Object?>>[];
    for (var index = 0; index < (detail?.thumbnails.length ?? 0); index++) {
      final preview = presentation.thumbnail(index)!;
      final key = 'thumb:$index';
      images[key] = preview.image;
      thumbs.add({
        'id': key,
        'source': preview.image.path ?? preview.image.url,
        if (preview.crop != null) 'crop': preview.crop,
      });
    }
    final tagGroups = <Map<String, Object?>>[];
    for (final entry in detail?.tags.entries ?? const <MapEntry<String, List<GalleryTag>>>[]) {
      final chips = <Map<String, Object?>>[];
      for (final tag in entry.value) {
        final key = 'tag:${tag.tagData.namespace}:${tag.tagData.key}';
        tags[key] = tag;
        searches[key] = GalleryDetailPresentation.tagSearchKeyword(tag);
        chips.add({
          'id': key,
          'title': tag.tagData.tagName ?? tag.tagData.key,
          'color': tag.color?.toARGB32(),
          'background': tag.backgroundColor?.toARGB32(),
        });
      }
      tagGroups.add({
        'title': preferenceSetting.enableTagZHTranslation.isTrue
            ? EHNamespace.findNameSpaceFromDescOrAbbr(entry.key)?.chineseDesc ?? entry.key
            : entry.key,
        'tags': chips,
      });
    }
    if (logic.similarSearchKeyword case final keyword?) {
      searches['similar'] = keyword;
    }
    if (logic.uploaderSearchKeyword case final keyword?) {
      searches['uploader'] = keyword;
    }

    Map<String, Object?> stat(IconData icon, Object? value) => {'icon': nativeIcon(icon), 'text': value?.toString() ?? '…'};
    final language = stat(Icons.language, detail?.language ?? summary?.language ?? metadata?.language);
    final favorites = stat(Icons.favorite, detail?.favoriteCount);
    final ratingCount = stat(Icons.star, detail?.ratingCount);
    final pageCount = stat(Icons.collections, presentation.pageCount);
    final size = stat(Icons.archive, detail?.size ?? metadata?.size);
    final publishTime = stat(Icons.cloud_upload, detail?.publishTime ?? summary?.publishTime ?? metadata?.publishTime);

    packet = {
      'title': title,
      'subtitle': preferenceSetting.showAllGalleryTitles.isTrue && alternateTitle != title ? alternateTitle : null,
      'uploader': logic.uploader,
      'metadataLabel': detail != null && showMetadataButton ? 'details'.tr : null,
      'cover': cover?.path ?? cover?.url,
      'coverWidth': 140.0,
      'coverHeight': 200.0,
      if (cover?.width != null && cover?.height != null && cover!.width! > 0 && cover.height! > 0)
        'coverRatio': cover.height! / cover.width!,
      'summaryColumns': compact
          ? [
              [language, ratingCount, pageCount],
              [size, favorites, publishTime]
            ]
          : [
              [language, pageCount],
              [favorites, ratingCount],
              [size, publishTime]
            ],
      'rating': presentation.rating,
      'ratingText': detail?.realRating.toString(),
      'ratingIcons': [nativeIcon(Icons.star), nativeIcon(Icons.star_half), nativeIcon(Icons.star_border)],
      'category': category,
      'categoryColor': UIConfig.galleryCategoryColor[category]?.toARGB32(),
      'actions': [
        for (final action in GalleryDetailAction.values)
          _control(
            action,
            presentation.control(action),
            interactive: interactiveActions?.contains(action) ?? true,
            canHold: longPressActions?.contains(action) ?? true,
          ),
      ],
      'actionWidth': UIConfig.detailsPageActionExtent,
      'tags': tagGroups,
      'tagContextMenu': tagContextMenu,
      'commentsLabel': comments == null ? null : (comments.isEmpty ? 'noComments'.tr : 'allComments'.tr),
      'commentHeadingHeight': UIConfig.detailsPageCommentIndicatorHeight,
      'commentWidth': UIConfig.detailsPageCommentsWidth,
      'commentHeight': UIConfig.detailsPageCommentsRegionHeight,
      'comments': [
        for (final comment in comments ?? [])
          {
            'author': comment.username ?? 'unknownUser'.tr,
            if (includeCommentActions) ...{
              'id': comment.id,
              'fromMe': comment.fromMe,
              'votedUp': comment.votedUp,
              'votedDown': comment.votedDown,
            },
            ...nativeCommentText(comment.content, imageLabel: 'image'.tr, baseUrl: state.galleryUrl.url),
            'time': preferenceSetting.showUtcTime.isTrue ? comment.time : DateUtil.transformUtc2LocalTimeString(comment.time),
            'score': comment.score.isEmpty ? 'uploader'.tr : comment.score,
          },
      ],
      'thumbs': thumbs,
      'columns': styleSetting.crossAxisCountInDetailPage.value ?? 0,
      'moreThumbnails': detail != null && state.nextPageIndexToLoadThumbnails < detail.thumbnailsPageCount,
      'thumbnailPage': state.nextPageIndexToLoadThumbnails,
      'thumbnailLoading': state.loadingThumbnailsState == LoadingState.loading,
      'thumbnailError': state.loadingThumbnailsState == LoadingState.error ? 'failToGetThumbnails'.tr : null,
      'loading': state.loadingState == LoadingState.loading,
      'error': state.loadingState == LoadingState.error ? state.errorMessage ?? 'getGalleryDetailFailed'.tr : null,
      'newVersion': detail?.newVersionGalleryUrl == null ? null : 'thisGalleryHasANewVersion'.tr,
      'copyright': state.copyRighter,
    };
  }

  late final Map<String, Object?> packet;
  final images = <String, GalleryImage>{};
  final tags = <String, GalleryTag>{};
  final searches = <String, String>{};

  static Map<String, Object?> _control(GalleryDetailAction action, GalleryDetailControl control,
          {required bool interactive, required bool canHold}) =>
      {
        'id': action.name,
        'title': control.title,
        'icon': nativeIcon(control.icon),
        'enabled': control.enabled && interactive,
        'longPress': control.enabled && interactive && canHold && control.longPress,
      };
}
