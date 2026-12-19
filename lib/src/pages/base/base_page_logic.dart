import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:extended_image/extended_image.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/extension/dio_exception_extension.dart';
import 'package:jhentai/src/extension/get_logic_extension.dart';
import 'package:jhentai/src/model/gallery_page.dart';
import 'package:jhentai/src/model/search_config.dart';
import 'package:jhentai/src/setting/preference_setting.dart';
import 'package:jhentai/src/widget/eh_search_config_dialog.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../../exception/eh_site_exception.dart';
import '../../mixin/scroll_to_top_logic_mixin.dart';
import '../../mixin/scroll_to_top_state_mixin.dart';
import '../../model/gallery.dart';
import '../../routes/routes.dart';
import '../../service/gallery_search_service.dart';
import '../../service/native_browse_service.dart';
import '../../service/local_block_rule_service.dart';
import '../../service/tag_translation_service.dart';
import '../../setting/user_setting.dart';
import '../../service/log.dart';
import '../../utils/route_util.dart';
import '../../utils/snack_util.dart';
import '../../utils/toast_util.dart';
import '../../utils/uuid_util.dart';
import '../../widget/loading_state_indicator.dart';
import '../details/details_page_logic.dart';
import 'base_page_state.dart';

abstract class BasePageLogic extends GetxController with Scroll2TopLogicMixin {
  BasePageState get state;

  @override
  Scroll2TopStateMixin get scroll2TopState => state;

  @override
  void jump2Top() {
    state.nativeGalleryOffset = 0;
    state.moveNativeGalleryToTop?.call(false);
    super.jump2Top();
  }

  @override
  void scroll2Top() {
    final move = state.moveNativeGalleryToTop;
    if (move == null) {
      super.scroll2Top();
    } else {
      move(true);
    }
  }

  final String appBarId = 'appBarId';
  final String bodyId = 'bodyId';
  final String refreshStateId = 'refreshStateId';
  final String loadingStateId = 'loadingStateId';

  bool get useSearchConfig;

  String get searchConfigKey => runtimeType.toString();

  bool get autoLoadForFirstTime => true;

  bool get autoLoadNeedLogin => false;

  @override
  Future<void> onInit() async {
    super.onInit();

    if (useSearchConfig) {
      GallerySearchService.loadConfig(searchConfigKey).then((config) {
        if (config != null) {
          state.searchConfig = config;
        }
      }).whenComplete(() {
        state.searchConfigInitCompleter.complete();
      });
    } else {
      state.searchConfigInitCompleter.complete();
    }

    if (autoLoadForFirstTime) {
      if (autoLoadNeedLogin && !userSetting.hasLoggedIn()) {
        state.loadingState = LoadingState.noData;
        updateSafely([bodyId]);
        Get.engine.addPostFrameCallback((_) => toast('needLoginToOperate'.tr));
        return;
      }

      loadMore();
    }
  }

  /// pull-down
  Future<void> handlePullDown() async {
    if (state.prevGid == null) {
      return handleRefresh();
    }

    return loadBefore();
  }

  /// not clear current data before refresh
  /// [updateId] is for subclass to override
  Future<void> handleRefresh({String? updateId}) async {
    if (state.refreshState == LoadingState.loading) {
      return;
    }

    state.refreshState = LoadingState.loading;
    updateSafely([refreshStateId]);

    GalleryPageInfo galleryPage;
    try {
      galleryPage = await getGalleryPage();
    } on DioException catch (e) {
      log.error('refreshGalleryFailed'.tr, e.errorMsg);
      snack('refreshGalleryFailed'.tr, e.errorMsg ?? '', isShort: true);
      state.refreshState = LoadingState.error;
      updateSafely([refreshStateId]);
      return;
    } on EHSiteException catch (e) {
      log.error('refreshGalleryFailed'.tr, e.message);
      snack(
        'refreshGalleryFailed'.tr,
        e.message,
        isShort: true,
        onPressed: e.referLink == null ? null : () => launchUrlString(e.referLink!, mode: LaunchMode.externalApplication),
      );
      state.refreshState = LoadingState.error;
      updateSafely([refreshStateId]);
      return;
    } catch (e) {
      log.error('refreshGalleryFailed'.tr, e.toString());
      snack('refreshGalleryFailed'.tr, e.toString(), isShort: true);
      state.refreshState = LoadingState.error;
      updateSafely([refreshStateId]);
      return;
    }

    await applyGalleryPage(galleryPage, replace: true);
    state.galleryCollectionKey = Key(newUUID());
    state.refreshState = LoadingState.idle;

    if (updateId != null) {
      updateSafely([updateId]);
    } else {
      updateSafely();
    }
  }

  /// clear current data first, then refresh
  Future<void> handleClearAndRefresh() async {
    if (state.loadingState == LoadingState.loading) {
      return;
    }

    state.loadingState = LoadingState.loading;

    state.galleries.clear();
    state.prevGid = null;
    state.nextGid = null;
    state.seek = DateTime.now();
    state.totalCount = null;
    state.favoriteSortOrder = null;

    jump2Top();

    updateSafely();

    return loadMore(checkLoadingState: false);
  }

  /// pull-down to load page before(after jumping to a certain page), after load, we must restore [state.downloadState]
  /// to [prevState] in case of [prevState] is [noMore]
  Future<void> loadBefore() async {
    if (state.loadingState == LoadingState.loading) {
      return;
    }

    LoadingState prevState = state.loadingState;
    state.loadingState = LoadingState.loading;

    GalleryPageInfo galleryPage;
    try {
      galleryPage = await getGalleryPage(prevGid: state.prevGid);
    } on DioException catch (e) {
      log.error('getGalleriesFailed'.tr, e.errorMsg);
      snack('getGalleriesFailed'.tr, e.errorMsg ?? '', isShort: true);
      state.loadingState = prevState;
      updateSafely([loadingStateId]);
      return;
    } on EHSiteException catch (e) {
      log.error('getGalleriesFailed'.tr, e.message);
      snack(
        'getGalleriesFailed'.tr,
        e.message,
        isShort: true,
        onPressed: e.referLink == null ? null : () => launchUrlString(e.referLink!, mode: LaunchMode.externalApplication),
      );
      state.loadingState = prevState;
      updateSafely([loadingStateId]);
      return;
    } catch (e) {
      log.error('getGalleriesFailed'.tr, e.toString());
      snack('getGalleriesFailed'.tr, e.toString(), isShort: true);
      state.loadingState = prevState;
      updateSafely([loadingStateId]);
      return;
    }

    List<Gallery> galleries = await postHandleNewGalleries(galleryPage.galleries);

    state.galleries.insertAll(0, galleries);
    state.totalCount = galleryPage.totalCount;
    state.prevGid = galleryPage.prevGid;
    state.favoriteSortOrder = galleryPage.favoriteSortOrder;

    state.loadingState = prevState;

    updateSafely();
  }

  /// has scrolled to bottom, so need to load more data.
  Future<void> loadMore({bool checkLoadingState = true}) async {
    if (checkLoadingState && state.loadingState == LoadingState.loading) {
      return;
    }

    state.loadingState = LoadingState.loading;
    updateSafely([loadingStateId]);

    GalleryPageInfo galleryPage;
    try {
      galleryPage = await getGalleryPage(nextGid: state.nextGid);
    } on DioException catch (e) {
      log.error('getGalleriesFailed'.tr, e.errorMsg);
      snack('getGalleriesFailed'.tr, e.errorMsg ?? '', isShort: true);
      state.loadingState = LoadingState.error;
      updateSafely([loadingStateId]);
      return;
    } on EHSiteException catch (e) {
      log.error('getGalleriesFailed'.tr, e.message);
      snack(
        'getGalleriesFailed'.tr,
        e.message,
        isShort: true,
        onPressed: e.referLink == null ? null : () => launchUrlString(e.referLink!, mode: LaunchMode.externalApplication),
      );
      state.loadingState = LoadingState.error;
      updateSafely([loadingStateId]);
      return;
    } catch (e) {
      log.error('getGalleriesFailed'.tr, e.toString());
      snack('getGalleriesFailed'.tr, e.toString(), isShort: true);
      state.loadingState = LoadingState.error;
      updateSafely([loadingStateId]);
      return;
    }

    await applyGalleryPage(galleryPage);

    updateSafely();
  }

  Future<void> jumpPage(DateTime dateTime) async {
    if (state.loadingState == LoadingState.loading) {
      return;
    }

    log.info('Jump page to $dateTime');

    state.galleries.clear();
    state.loadingState = LoadingState.loading;
    updateSafely();

    jump2Top();

    GalleryPageInfo galleryPage;
    try {
      galleryPage = await getGalleryPage(nextGid: state.nextGid, prevGid: state.prevGid, seek: dateTime);
    } on DioException catch (e) {
      log.error('getGalleriesFailed'.tr, e.errorMsg);
      snack('getGalleriesFailed'.tr, e.errorMsg ?? '', isShort: true);
      state.loadingState = LoadingState.error;
      updateSafely([loadingStateId]);
      return;
    } on EHSiteException catch (e) {
      log.error('getGalleriesFailed'.tr, e.message);
      snack(
        'getGalleriesFailed'.tr,
        e.message,
        isShort: true,
        onPressed: e.referLink == null ? null : () => launchUrlString(e.referLink!, mode: LaunchMode.externalApplication),
      );
      state.loadingState = LoadingState.error;
      updateSafely([loadingStateId]);
      return;
    } catch (e) {
      log.error('getGalleriesFailed'.tr, e.toString());
      snack('getGalleriesFailed'.tr, e.toString(), isShort: true);
      updateSafely([loadingStateId]);
      return;
    }

    List<Gallery> galleries = await postHandleNewGalleries(galleryPage.galleries);

    state.galleries = galleries;
    state.totalCount = galleryPage.totalCount;
    state.prevGid = galleryPage.prevGid;
    state.nextGid = galleryPage.nextGid;
    state.favoriteSortOrder = galleryPage.favoriteSortOrder;
    state.galleryCollectionKey = Key(newUUID());

    state.seek = dateTime;

    if (state.nextGid == null && state.prevGid == null && state.galleries.isEmpty) {
      state.loadingState = LoadingState.noData;
    } else if (state.nextGid == null) {
      state.loadingState = LoadingState.noMore;
    } else {
      state.loadingState = LoadingState.idle;
    }

    updateSafely();
  }

  Future<void> handleTapJumpButton() async {
    DateTime? dateTime = await showDatePicker(
      context: Get.context!,
      initialDate: state.seek,
      currentDate: DateTime.now(),
      firstDate: DateTime(2007),
      lastDate: DateTime.now(),
      initialEntryMode: DatePickerEntryMode.calendarOnly,
    );

    if (dateTime != null) {
      jumpPage(dateTime);
    }
  }

  Future<void> handleTapFilterButton([EHSearchConfigDialogType searchConfigDialogType = EHSearchConfigDialogType.filter]) async {
    await state.searchConfigInitCompleter.future;

    final native = searchConfigDialogType == EHSearchConfigDialogType.filter
        ? await NativeBrowseService.editFilter(state.searchConfig) : (handled: false, config: null);
    final searchConfig = native.handled
        ? native.config
        : (await Get.dialog<Map<String, dynamic>>(
            EHSearchConfigDialog(searchConfig: state.searchConfig, type: searchConfigDialogType),
          ))?['searchConfig'] as SearchConfig?;
    if (searchConfig == null) return;
    state.searchConfig = searchConfig;

    /// No need to save at search page
    if (useSearchConfig) {
      await saveSearchConfig(searchConfig);
    }

    handleClearAndRefresh();
  }

  void handleTapGalleryCard(Gallery gallery, {Uint8List? coverPreview}) {
    toRoute(
      Routes.details,
      arguments: DetailsPageArgument(galleryUrl: gallery.galleryUrl, gallery: gallery, coverPreview: coverPreview),
    );
  }

  void handleLongPressCard(BuildContext context, Gallery gallery, {Offset? position}) async {}

  void handleSecondaryTapCard(BuildContext context, Gallery gallery, {Offset? position}) async {}

  Future<GalleryPageInfo> getGalleryPage({String? prevGid, String? nextGid, DateTime? seek}) async {
    log.info('$runtimeType get data, prevGid:$prevGid, nextGid:$nextGid');

    await state.searchConfigInitCompleter.future;

    return GallerySearchService.requestPage(config: state.searchConfig, prevGid: prevGid, nextGid: nextGid, seek: seek);
  }

  Future<void> saveSearchConfig(SearchConfig searchConfig) => GallerySearchService.saveConfig(searchConfigKey, searchConfig);

  /// Applies an initial/refresh page or appends the next page using the
  /// same result, deduplication and pagination rules on both platforms.
  Future<void> applyGalleryPage(GalleryPageInfo page, {bool replace = false, bool preloadCovers = true}) async {
    final galleries = preloadCovers
        ? await postHandleNewGalleries(page.galleries, cleanDuplicate: !replace)
        : await _postHandleNewGalleries(page.galleries, cleanDuplicate: !replace, preloadCovers: false);
    if (replace) {
      state.galleries = galleries;
      state.prevGid = page.prevGid;
    } else {
      state.galleries.addAll(galleries);
    }
    state.totalCount = page.totalCount;
    state.nextGid = page.nextGid;
    state.favoriteSortOrder = page.favoriteSortOrder;
    if (state.nextGid == null && state.prevGid == null && state.galleries.isEmpty) {
      state.loadingState = LoadingState.noData;
    } else if (state.nextGid == null) {
      state.loadingState = LoadingState.noMore;
    } else {
      state.loadingState = LoadingState.idle;
    }
  }

  Future<List<Gallery>> postHandleNewGalleries(List<Gallery> galleries, {bool cleanDuplicate = true}) {
    return _postHandleNewGalleries(galleries, cleanDuplicate: cleanDuplicate, preloadCovers: true);
  }

  Future<List<Gallery>> _postHandleNewGalleries(List<Gallery> galleries, {bool cleanDuplicate = true, bool preloadCovers = true}) async {
    if (cleanDuplicate) {
      _cleanDuplicateGallery(galleries);
    }

    await _translateGalleryTagsIfNeeded(galleries);

    List<Gallery> filteredGalleries = await _filterByBlockingRules(galleries);

    if (preloadCovers && preferenceSetting.preloadGalleryCover.isTrue) {
      for (Gallery gallery in galleries) {
        getNetworkImageData(gallery.cover.url, useCache: true);
      }
    }

    return filteredGalleries;
  }

  /// deal with the first and last page
  void _cleanDuplicateGallery(List<Gallery> newGalleries) {
    newGalleries.removeWhere((newGallery) => state.galleries.firstWhereOrNull((e) => e.galleryUrl == newGallery.galleryUrl) != null);
  }

  Future<List<Gallery>> _filterByBlockingRules(List<Gallery> newGalleries) async {
    if (newGalleries.isEmpty) {
      return newGalleries;
    }

    // if all galleries are filtered, we keep the first one to indicate it
    List<Gallery> filteredGalleries = await localBlockRuleService.executeRules(newGalleries);
    if (filteredGalleries.isNotEmpty) {
      return filteredGalleries;
    } else {
      return newGalleries.sublist(0, 1).map((g) => g..blockedByLocalRules = true).toList();
    }
  }

  Future<void> _translateGalleryTagsIfNeeded(List<Gallery> galleries) async {
    await tagTranslationService.translateGalleriesTagsIfNeeded(galleries.map((g) => g.tags));
  }
}
