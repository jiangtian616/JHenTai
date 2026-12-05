import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/enum/config_enum.dart';
import 'package:jhentai/src/extension/get_logic_extension.dart';
import 'package:jhentai/src/service/local_config_service.dart';
import 'package:jhentai/src/service/log.dart';
import 'package:jhentai/src/service/tag_translation_service.dart';
import 'package:jhentai/src/utils/convert_util.dart';
import 'package:jhentai/src/utils/string_uril.dart';
import 'package:jhentai/src/widget/loading_state_indicator.dart';
import 'package:throttling/throttling.dart';

import '../../config/ui_config.dart';
import '../../database/database.dart';
import '../../mixin/update_global_gallery_status_logic_mixin.dart';
import '../../model/gallery_image.dart';
import '../../model/read_page_info.dart';
import '../../routes/routes.dart';
import '../../service/archive_download_service.dart';
import '../../service/gallery_download/download_path_resolver.dart';
import '../../service/gallery_download/gallery_download_service.dart';
import '../../service/super_resolution_service.dart';
import '../../setting/preference_setting.dart';
import '../../setting/read_setting.dart';
import '../../utils/date_util.dart';
import '../../utils/process_util.dart';
import '../../utils/read_page_info_util.dart';
import '../../utils/route_util.dart';
import '../../utils/table.dart' as t;
import '../../widget/eh_alert_dialog.dart';
import '../../widget/eh_context_menu.dart';
import '../../widget/eh_download_dialog.dart';
import 'download_search_state.dart';

class DownloadSearchLogic extends GetxController with UpdateGlobalGalleryStatusLogicMixin {
  final DownloadSearchState state = DownloadSearchState();

  final String loadingStateId = 'loadingStateId';
  final String searchFieldId = 'searchFieldId';
  final String bodyId = 'bodyId';

  late final TextEditingController textEditingController;
  late final FocusNode searchFocusNode;
  late final Debouncing searchDebouncing;
  late final ScrollController scrollController;

  LoadingState loadingState = LoadingState.idle;

  @override
  Future<void> onInit() async {
    super.onInit();

    textEditingController = TextEditingController();
    searchFocusNode = FocusNode();
    searchDebouncing = Debouncing(duration: const Duration(milliseconds: 300));
    scrollController = ScrollController();

    String? code = await localConfigService.read(configKey: ConfigEnum.downloadSearchPageType);
    if (code != null) {
      state.searchType = DownloadSearchConfigTypeEnum.fromCode(int.tryParse(code) ?? 1);
    }
    state.searchTypeCompleter.complete();
  }

  @override
  void onClose() {
    textEditingController.dispose();
    searchFocusNode.dispose();
    searchDebouncing.close();
    scrollController.dispose();
    super.onClose();
  }

  void handleTapClearButton() {
    textEditingController.clear();
  }

  void handleSearchFieldChanged(String value) {
    if (value.isBlank!) {
      return;
    }
    searchDebouncing.debounce(() => search(value));
  }

  Future<void> search(String value) async {
    log.info('search downloaded info: $value');

    if (loadingState == LoadingState.loading) {
      return;
    }

    loadingState = LoadingState.loading;
    state.galleries.clear();
    state.archives.clear();
    updateSafely([loadingStateId]);

    List<TagData> allGalleryTags = galleryDownloadService.galleries.map((g) => g.tags).mapMany(tagDataString2TagDataList).toList();
    List<TagData> allArchiveTags = archiveDownloadService.archives.map((a) => a.tags).mapMany(tagDataString2TagDataList).toList();
    List<TagData> allTags = {...allGalleryTags, ...allArchiveTags}.toList();
    List<TagData> translatedTags = await tagTranslationService.translateTagDatasIfNeeded(allTags);
    t.Table<String, String, TagData> translatedTagDataTable = t.Table();
    for (TagData tag in translatedTags) {
      translatedTagDataTable.put(tag.namespace, tag.key, tag);
    }

    List<GallerySearchVO> galleries = galleryDownloadService.galleries
        .map(
          (g) => GallerySearchVO(
            gid: g.gid,
            token: g.token,
            title: g.title,
            category: g.category,
            pageCount: g.pageCount,
            galleryUrl: g.galleryUrl,
            oldVersionGalleryUrl: g.oldVersionGalleryUrl,
            uploader: g.uploader,
            publishTime: preferenceSetting.showUtcTime.isTrue ? g.publishTime : DateUtil.transformUtc2LocalTimeString(g.publishTime),
            insertTime: g.insertTime,
            downloadOriginalImage: g.downloadOriginalImage,
            priority: g.priority,
            sortOrder: g.sortOrder,
            groupName: g.group,
            tags: tagDataString2TagDataList(g.tags).map((tagData) => translatedTagDataTable.get(tagData.namespace, tagData.key) ?? tagData).toList(),
            tagRefreshTime: g.tagRefreshTime,
          ),
        )
        .toList();
    List<ArchiveSearchVO> archives = archiveDownloadService.archives.map((a) {
      return ArchiveSearchVO(
        gid: a.gid,
        token: a.token,
        title: a.title,
        category: a.category,
        pageCount: a.pageCount,
        galleryUrl: a.galleryUrl,
        coverUrl: a.coverUrl,
        uploader: a.uploader,
        size: a.size,
        publishTime: preferenceSetting.showUtcTime.isTrue ? a.publishTime : DateUtil.transformUtc2LocalTimeString(a.publishTime),
        archivePageUrl: a.archivePageUrl,
        downloadPageUrl: a.downloadPageUrl,
        downloadUrl: a.downloadUrl,
        isOriginal: a.isOriginal,
        insertTime: a.insertTime,
        sortOrder: a.sortOrder,
        groupName: a.groupName,
        tags: tagDataString2TagDataList(a.tags).map((tagData) => translatedTagDataTable.get(tagData.namespace, tagData.key) ?? tagData).toList(),
        tagRefreshTime: a.tagRefreshTime,
      );
    }).toList();

    await state.searchTypeCompleter.future;
    if (state.searchType == DownloadSearchConfigTypeEnum.regex) {
      RegExp? regExp;
      try {
        regExp = RegExp(value);
      } catch (_) {
        loadingState = LoadingState.success;
        updateSafely([loadingStateId, bodyId]);
        return;
      }

      state.galleries = galleries.where((g) {
        if (regExp!.hasMatch(g.title)) {
          return true;
        }
        if (!isEmptyOrNull(g.uploader) && regExp.hasMatch(g.uploader!)) {
          return true;
        }
        for (TagData tagData in g.tags) {
          if (regExp.hasMatch('${tagData.namespace}:${tagData.key}')) {
            return true;
          }
          if (tagData.translatedNamespace != null && tagData.tagName != null && regExp.hasMatch('${tagData.translatedNamespace}:${tagData.tagName}')) {
            return true;
          }
        }
        return false;
      }).toList();
      state.archives = archives.where((a) {
        if (regExp!.hasMatch(a.title)) {
          return true;
        }
        if (!isEmptyOrNull(a.uploader) && regExp.hasMatch(a.uploader!)) {
          return true;
        }
        for (TagData tagData in a.tags) {
          if (regExp.hasMatch('${tagData.namespace}:${tagData.key}')) {
            return true;
          }
          if (tagData.translatedNamespace != null && tagData.tagName != null && regExp.hasMatch('${tagData.translatedNamespace}:${tagData.tagName}')) {
            return true;
          }
        }
        return false;
      }).toList();
    } else {
      // Treat whitespace-separated simple-search terms as an AND query. Each
      // term may match a different field or tag on the same downloaded item.
      final List<String> keywords = value.trim().split(RegExp(r'\s+'));
      state.galleries = galleries.where((g) {
        final List<String> searchableFields = [
          g.title,
          if (!isEmptyOrNull(g.uploader)) g.uploader!,
          for (final TagData tagData in g.tags) ...[
            '${tagData.namespace}:${tagData.key}',
            if (tagData.translatedNamespace != null && tagData.tagName != null) '${tagData.translatedNamespace}:${tagData.tagName}',
          ],
        ];
        return keywords.every((keyword) => searchableFields.any((field) => field.contains(keyword)));
      }).toList();
      state.archives = archives.where((a) {
        final List<String> searchableFields = [
          a.title,
          if (!isEmptyOrNull(a.uploader)) a.uploader!,
          for (final TagData tagData in a.tags) ...[
            '${tagData.namespace}:${tagData.key}',
            if (tagData.translatedNamespace != null && tagData.tagName != null) '${tagData.translatedNamespace}:${tagData.tagName}',
          ],
        ];
        return keywords.every((keyword) => searchableFields.any((field) => field.contains(keyword)));
      }).toList();
    }

    loadingState = LoadingState.success;
    updateSafely([loadingStateId, bodyId]);
  }

  Future<void> toggleSearchType() async {
    await state.searchTypeCompleter.future;

    state.searchType = state.searchType == DownloadSearchConfigTypeEnum.simple ? DownloadSearchConfigTypeEnum.regex : DownloadSearchConfigTypeEnum.simple;
    updateSafely([searchFieldId]);
    handleSearchFieldChanged(textEditingController.text);
    await localConfigService.write(configKey: ConfigEnum.downloadSearchPageType, value: state.searchType.code.toString());
  }

  Future<void> goToGalleryReadPage(GallerySearchVO gallery) async {
    if (!galleryDownloadService.containGallery(gallery.gid)) {
      return;
    }

    if (readSetting.useThirdPartyViewer.isTrue && readSetting.thirdPartyViewerPath.value != null) {
      GalleryDownloadInfo galleryData = galleryDownloadService.galleryDownloadInfos[gallery.gid]!;
      openThirdPartyViewer(DownloadPathResolver.computeGalleryDownloadAbsolutePath(galleryData.toGalleryDownloadedData()));
    } else {
      String? string = await localConfigService.read(configKey: ConfigEnum.readIndexRecord, subConfigKey: gallery.gid.toString());
      int readIndexRecord = (string == null ? 0 : (int.tryParse(string) ?? 0));

      /// Ensure image list is resident before entering read page.
      await galleryDownloadService.galleryDownloadInfos[gallery.gid]!.ensureImagesLoaded();

      ReadDirection? readDirection = isWebtoonGalleryFromTagDataList(gallery.tags) ? ReadDirection.top2bottomList : null;

      toRoute(
        Routes.read,
        arguments: ReadPageInfo(
          mode: ReadMode.downloaded,
          gid: gallery.gid,
          token: gallery.token,
          galleryTitle: gallery.title,
          galleryUrl: gallery.galleryUrl,
          initialIndex: readIndexRecord,
          readProgressRecordStorageKey: gallery.gid.toString(),
          pageCount: gallery.pageCount,
          useSuperResolution: superResolutionService.get(gallery.gid, SuperResolutionType.gallery) != null,
          readDirection: readDirection,
          adjacentGalleryFinder: (bool next) => findAdjacentDownloadedGallery(gallery.gid, next),
        ),
      );
    }
  }

  Future<void> goToArchiveReadPage(ArchiveSearchVO archive) async {
    if (archiveDownloadService.archiveDownloadInfos[archive.gid]?.archiveStatus != ArchiveStatus.completed) {
      return;
    }

    if (readSetting.useThirdPartyViewer.isTrue && readSetting.thirdPartyViewerPath.value != null) {
      ArchiveDownloadedData archiveData = archiveDownloadService.archives.firstWhere((a) => a.gid == archive.gid);
      openThirdPartyViewer(archiveDownloadService.computeArchiveUnpackingPath(archiveData));
    } else {
      String? string = await localConfigService.read(configKey: ConfigEnum.readIndexRecord, subConfigKey: archive.gid.toString());
      int readIndexRecord = (string == null ? 0 : (int.tryParse(string) ?? 0));

      List<GalleryImage> images = await archiveDownloadService.getUnpackedImages(archive.gid);

      ReadDirection? readDirection = isWebtoonGalleryFromTagDataList(archive.tags) ? ReadDirection.top2bottomList : null;

      toRoute(
        Routes.read,
        arguments: ReadPageInfo(
          mode: ReadMode.archive,
          gid: archive.gid,
          galleryTitle: archive.title,
          galleryUrl: archive.galleryUrl,
          initialIndex: readIndexRecord,
          pageCount: images.length,
          isOriginal: archive.isOriginal,
          readProgressRecordStorageKey: archive.gid.toString(),
          images: images,
          useSuperResolution: superResolutionService.get(archive.gid, SuperResolutionType.archive) != null,
          readDirection: readDirection,
          adjacentGalleryFinder: (bool next) => findAdjacentArchive(archive.gid, next),
        ),
      );
    }
  }

  void onLongPressGallery(BuildContext context, GallerySearchVO gallery, {Offset? position}) {
    showEHContextMenu(
      context,
      position: position,
      actions: [
        EHContextMenuAction(
          text: 'changeGroup'.tr,
          onTap: () => handleChangeGalleryGroup(gallery),
        ),
        EHContextMenuAction(
          text: 'deleteTaskAndImages'.tr,
          color: UIConfig.alertColor(context),
          onTap: () => handleRemoveGallery(gallery, context),
        ),
      ],
    );
  }

  void onLongPressArchive(BuildContext context, ArchiveSearchVO archive, {Offset? position}) {
    showEHContextMenu(
      context,
      position: position,
      actions: [
        EHContextMenuAction(
          text: 'changeGroup'.tr,
          onTap: () => handleChangeArchiveGroup(archive),
        ),
        EHContextMenuAction(
          text: 'delete'.tr,
          color: UIConfig.alertColor(context),
          onTap: () => handleRemoveArchive(archive),
        ),
      ],
    );
  }

  Future<void> handleChangeGalleryGroup(GallerySearchVO gallery) async {
    String oldGroup = galleryDownloadService.galleryDownloadInfos[gallery.gid]!.group;

    ({String group, bool downloadOriginalImage})? result = await Get.dialog(
      EHDownloadDialog(
        title: 'changeGroup'.tr,
        currentGroup: oldGroup,
        candidates: galleryDownloadService.allGroups,
      ),
    );

    if (result == null) {
      return;
    }

    String newGroup = result.group;
    if (newGroup == oldGroup) {
      return;
    }

    await galleryDownloadService.updateGroupByGid(gallery.gid, newGroup);

    update([bodyId]);
  }

  void handleRemoveGallery(GallerySearchVO gallery, BuildContext context) async {
    bool isUpdatingDependent = galleryDownloadService.isUpdatingDependent(gallery.gid);

    if (isUpdatingDependent) {
      bool? result = await showDialog(
        context: context,
        builder: (_) => EHDialog(
          title: 'delete'.tr + '?',
          content: 'deleteUpdatingDependentHint'.tr,
        ),
      );
      if (result == null || !result) {
        return;
      }
    } else if (preferenceSetting.confirmDestructiveActions.isTrue) {
      bool? result = await Get.dialog(EHDialog(title: 'delete'.tr + '?'));
      if (result == null || !result) {
        return;
      }
    }

    state.galleries.remove(gallery);
    await galleryDownloadService.deleteGalleryByGid(gallery.gid);
    update([bodyId]);
    updateGlobalGalleryStatus();
  }

  Future<void> handleChangeArchiveGroup(ArchiveSearchVO archive) async {
    String oldGroup = archiveDownloadService.archiveDownloadInfos[archive.gid]!.group;

    ({String group, bool downloadOriginalImage})? result = await Get.dialog(
      EHDownloadDialog(
        title: 'changeGroup'.tr,
        currentGroup: oldGroup,
        candidates: archiveDownloadService.allGroups,
      ),
    );

    if (result == null) {
      return;
    }

    String newGroup = result.group;
    if (newGroup == oldGroup) {
      return;
    }

    await archiveDownloadService.updateArchiveGroup(archive.gid, newGroup);
    update([bodyId]);
  }

  Future<void> handleRemoveArchive(ArchiveSearchVO archive) async {
    if (preferenceSetting.confirmDestructiveActions.isTrue) {
      bool? result = await Get.dialog(EHDialog(title: 'delete'.tr + '?'));
      if (result == null || !result) {
        return;
      }
    }
    state.archives.remove(archive);
    await archiveDownloadService.deleteArchive(archive.gid);
    update([bodyId]);
    updateGlobalGalleryStatus();
  }
}
