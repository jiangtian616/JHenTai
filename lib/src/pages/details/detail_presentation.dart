import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../model/gallery_image.dart';
import '../../model/gallery_tag.dart';
import '../../service/archive_download_service.dart';
import '../../service/gallery_download/gallery_download_service.dart';
import '../../setting/preference_setting.dart';
import '../../widget/loading_state_indicator.dart';
import 'details_page_logic.dart';
import 'details_page_state.dart';

enum GalleryDetailAction { read, download, favorite, rating, archive, hh, similar, torrent }

typedef GalleryDetailControl = ({String title, IconData icon, bool enabled, bool longPress});
typedef GalleryThumbnailPreview = ({GalleryImage image, List<num>? crop});

/// The page state and action labels shared by the Flutter and iOS renderers.
class GalleryDetailPresentation {
  const GalleryDetailPresentation(this.logic, {this.readIndex = 0});

  final DetailsPageLogic logic;
  final int readIndex;

  DetailsPageState get state => logic.state;

  GalleryImage? get cover => state.galleryDetails?.cover ?? state.gallery?.cover ?? state.galleryMetadata?.cover;
  int? get pageCount => state.galleryDetails?.pageCount ?? state.gallery?.pageCount ?? state.galleryMetadata?.pageCount;
  int? get favoriteIndex => state.galleryDetails?.favoriteTagIndex ?? state.gallery?.favoriteTagIndex;
  bool get hasRated => state.galleryDetails?.hasRated ?? state.gallery?.hasRated ?? false;
  double get rating => state.galleryDetails?.rating ?? state.gallery?.rating ?? state.galleryMetadata?.rating ?? 0;
  GalleryDownloadInfo? get download => galleryDownloadService.galleryDownloadInfos[state.galleryUrl.gid];
  ArchiveStatus? get archiveStatus => archiveDownloadService.archiveDownloadInfos[state.galleryUrl.gid]?.archiveStatus;

  GalleryDetailControl control(GalleryDetailAction action) {
    final detail = state.galleryDetails;
    final summary = state.gallery;
    final downloadStatus = download?.downloadProgress.downloadStatus;
    final archive = archiveStatus;
    return switch (action) {
      GalleryDetailAction.read => (
          title: readIndex == 0 ? 'read'.tr : 'P${readIndex + 1}',
          icon: Icons.visibility,
          enabled: pageCount != null,
          longPress: false,
        ),
      GalleryDetailAction.download => (
          title: switch (downloadStatus) {
            DownloadStatus.paused => 'resume'.tr,
            DownloadStatus.downloading => 'pause'.tr,
            null => 'download'.tr,
            _ => detail?.newVersionGalleryUrl == null ? 'finished'.tr : 'update'.tr,
          },
          icon: switch (downloadStatus) {
            DownloadStatus.paused => Icons.play_circle_outline,
            DownloadStatus.downloading => Icons.pause_circle_outline,
            null => Icons.download,
            _ => detail?.newVersionGalleryUrl == null ? Icons.done : Icons.auto_awesome,
          },
          enabled: detail != null || summary?.pageCount != null,
          longPress: true,
        ),
      GalleryDetailAction.favorite => (
          title: detail?.favoriteTagName ?? summary?.favoriteTagName ?? 'favorite'.tr,
          icon: favoriteIndex == null ? Icons.favorite_border : Icons.favorite,
          enabled: (detail != null || summary != null) && state.favoriteState != LoadingState.loading,
          longPress: preferenceSetting.enableDefaultFavorite.isTrue,
        ),
      GalleryDetailAction.rating => (
          title: hasRated ? rating.toString() : 'rating'.tr,
          icon: hasRated ? Icons.star : Icons.star_border,
          enabled: (detail != null || summary != null) && state.ratingState != LoadingState.loading,
          longPress: false,
        ),
      GalleryDetailAction.archive => (
          title: archive?.name.tr ?? 'archive'.tr,
          icon: switch (archive) {
            null => Icons.archive,
            ArchiveStatus.needReUnlock => Icons.lock_open,
            ArchiveStatus.paused => Icons.play_circle_filled,
            ArchiveStatus.completed => Icons.check_circle,
            _ => Icons.pause_circle_filled,
          },
          enabled: detail != null,
          longPress: true,
        ),
      GalleryDetailAction.hh => (title: 'H@H', icon: Icons.cloud_download, enabled: detail != null, longPress: false),
      GalleryDetailAction.similar => (
          title: 'similar'.tr,
          icon: Icons.saved_search,
          enabled: logic.similarSearchKeyword != null,
          longPress: false,
        ),
      GalleryDetailAction.torrent => (
          title: '${'torrent'.tr}(${detail?.torrentCount ?? '.'})',
          icon: Icons.file_present,
          enabled: detail != null && detail.torrentCount != '0',
          longPress: false,
        ),
    };
  }

  GalleryThumbnailPreview? thumbnail(int index) {
    final thumbnails = state.galleryDetails?.thumbnails;
    if (thumbnails == null || index < 0 || index >= thumbnails.length) {
      return null;
    }
    final localImage = download?.imageAtSync(index);
    if (localImage?.downloadStatus == DownloadStatus.downloaded) {
      return (image: localImage!, crop: null);
    }

    final thumb = thumbnails[index];
    return (
      image: GalleryImage(url: thumb.thumbUrl),
      crop: !thumb.isLarge && thumb.offSet != null && thumb.thumbWidth != null && thumb.thumbHeight != null
          ? [thumb.offSet!, thumb.thumbWidth!, thumb.thumbHeight!]
          : null,
    );
  }

  static String tagSearchKeyword(GalleryTag tag) => '${tag.tagData.namespace}:"${tag.tagData.key}\$"';
}
