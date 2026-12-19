import 'package:jhentai/src/pages/search/desktop/desktop_search_page_tab_state.dart';
import 'package:jhentai/src/pages/search/mixin/new_search_argument.dart';

import '../../../model/search_config.dart';
import '../../../service/gallery_search_service.dart';
import '../../../setting/preference_setting.dart';
import '../../base/base_page_logic.dart';
import '../mixin/search_page_logic_mixin.dart';

class DesktopSearchPageTabLogic extends BasePageLogic with SearchPageLogicMixin {
  final NewSearchArgument newSearchArgument;
  final bool loadImmediately;

  @override
  final DesktopSearchPageTabState state = DesktopSearchPageTabState();

  DesktopSearchPageTabLogic(this.newSearchArgument, this.loadImmediately);

  @override
  Future<void> onReady() async {
    await state.searchConfigInitCompleter.future;

    state.searchConfig = GallerySearchService.resolve(
      state.searchConfig,
      keyword: newSearchArgument.keyword,
      behaviour: newSearchArgument.keywordSearchBehaviour ?? preferenceSetting.searchBehaviour.value,
      preset: newSearchArgument.rewriteSearchConfig,
    );

    if (loadImmediately) {
      handleClearAndRefresh();
    }
  }

  @override
  Future<void> saveSearchConfig(SearchConfig searchConfig) =>
      GallerySearchService.saveConfig(searchConfigKey, searchConfig.copyWith(keyword: '', tags: []));
}
