import 'dart:convert';

import 'package:get/get.dart';
import 'package:jhentai/src/pages/watched/watched_page_state.dart';

import '../../enum/config_enum.dart';
import '../../model/gallery_page.dart';
import '../../model/search_config.dart';
import '../../model/tag_set.dart';
import '../../network/eh_request.dart';
import '../../service/local_config_service.dart';
import '../../service/local_tag_service.dart';
import '../../setting/user_setting.dart';
import '../../utils/eh_spider_parser.dart';
import '../../utils/toast_util.dart';
import '../../widget/loading_state_indicator.dart';
import '../base/base_page_logic.dart';

class WatchedPageLogic extends BasePageLogic {
  @override
  bool get useSearchConfig => true;

  @override
  bool get autoLoadNeedLogin => state.source == WatchedSource.online;

  @override
  final WatchedPageState state = WatchedPageState();

  @override
  Future<void> onInit() async {
    if (!userSetting.hasLoggedIn() && localTagService.watchedTags.isNotEmpty) {
      state.source = WatchedSource.local;
    }
    await super.onInit();
  }

  List<({String query, List<WatchedTag> tags})> get localQueryChunks =>
      LocalTagService.buildQueryChunks(localTagService.watchedTags);

  @override
  Future<GalleryPageInfo> getGalleryPage({String? prevGid, String? nextGid, DateTime? seek}) async {
    if (state.source == WatchedSource.online) {
      return super.getGalleryPage(prevGid: prevGid, nextGid: nextGid, seek: seek);
    }

    await state.searchConfigInitCompleter.future;

    final List<({String query, List<WatchedTag> tags})> chunks = localQueryChunks;
    if (chunks.isEmpty) {
      return GalleryPageInfo(galleries: []);
    }

    state.currentLocalBatchIndex = state.currentLocalBatchIndex.clamp(0, chunks.length - 1);
    final SearchConfig localSearchConfig = state.searchConfig.copyWith(
      searchType: SearchType.gallery,
      keyword: chunks[state.currentLocalBatchIndex].query,
      tags: const [],
    );

    return ehRequest.requestGalleryPage(
      prevGid: prevGid,
      nextGid: nextGid,
      seek: seek,
      searchConfig: localSearchConfig,
      parser: EHSpiderParser.galleryPage2GalleryPageInfo,
    );
  }

  Future<void> handleChangeSource(WatchedSource newSource) async {
    if (state.loadingState == LoadingState.loading || newSource == state.source) {
      return;
    }
    if (newSource == WatchedSource.online && !userSetting.hasLoggedIn()) {
      toast('needLoginToOperate'.tr);
      return;
    }

    state.source = newSource;
    state.currentLocalBatchIndex = 0;
    await handleClearAndRefresh();
  }

  Future<void> handleChangeLocalBatch(int index) async {
    if (state.loadingState == LoadingState.loading || index == state.currentLocalBatchIndex) {
      return;
    }

    state.currentLocalBatchIndex = index;
    await handleClearAndRefresh();
  }

  @override
  Future<void> saveSearchConfig(SearchConfig searchConfig) async {
    await localConfigService.write(
      configKey: ConfigEnum.searchConfig,
      subConfigKey: searchConfigKey,
      value: jsonEncode(searchConfig.copyWith(keyword: '', tags: [])),
    );
  }
}
