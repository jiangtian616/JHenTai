import 'package:get/get.dart';
import 'package:jhentai/src/pages/search/mixin/new_search_argument.dart';
import 'package:jhentai/src/service/quick_search_service.dart';
import 'package:jhentai/src/utils/route_util.dart';
import 'package:jhentai/src/widget/loading_state_indicator.dart';

import '../model/jh_layout.dart';
import '../model/search_config.dart';
import '../pages/search/desktop/desktop_search_page_logic.dart';
import '../pages/search/mobile_v2/search_page_mobile_v2_logic.dart';
import '../routes/routes.dart';
import '../service/gallery_search_service.dart';
import '../setting/preference_setting.dart';
import '../setting/style_setting.dart';
import '../widget/eh_search_config_dialog.dart';

void openMobileSearch({NewSearchArgument? search, bool allowDuplicate = false}) {
  toRoute(Routes.mobileV2Search, arguments: search, preventDuplicates: !allowDuplicate);
}

Future<void> newSearch({String? keyword, SearchConfig? rewriteSearchConfig, bool forceNewRoute = false}) async {
  assert(keyword != null || rewriteSearchConfig != null);

  switch (styleSetting.actualLayout) {
    case LayoutMode.desktop:
      if (!isRouteAtTop(Routes.desktopSearch)) {
        toRoute(Routes.desktopSearch);
      }

      DesktopSearchPageLogic desktopSearchPageLogic = Get.find<DesktopSearchPageLogic>();
      if (forceNewRoute) {
        desktopSearchPageLogic.addNewTab(keyword: keyword, rewriteSearchConfig: rewriteSearchConfig);
      } else {
        await desktopSearchPageLogic.currentTabLogic.state.searchConfigInitCompleter.future;
        final state = desktopSearchPageLogic.currentTabLogic.state;
        state.searchConfig = GallerySearchService.resolve(
          state.searchConfig,
          keyword: keyword,
          behaviour: preferenceSetting.searchBehaviour.value,
          preset: rewriteSearchConfig,
          clearTagsForPartialSearch: true,
        );
        desktopSearchPageLogic.handleClearAndRefresh();
      }
      return;
    case LayoutMode.mobileV2:
    case LayoutMode.tabletV2:
      final activeSearch = SearchPageMobileV2Logic.current;
      if (activeSearch != null && isRouteAtTop(Routes.mobileV2Search) && !forceNewRoute) {
        if (activeSearch.state.loadingState == LoadingState.loading) return;
        await activeSearch.state.searchConfigInitCompleter.future;
        activeSearch.state.searchConfig = GallerySearchService.resolve(
          activeSearch.state.searchConfig,
          keyword: keyword,
          behaviour: preferenceSetting.searchBehaviour.value,
          preset: rewriteSearchConfig,
          clearTagsForPartialSearch: true,
        );
        activeSearch.handleClearAndRefresh();
        return;
      }

      openMobileSearch(
        search: NewSearchArgument(
          keyword: keyword,
          keywordSearchBehaviour: preferenceSetting.searchBehaviour.value,
          rewriteSearchConfig: rewriteSearchConfig,
        ),
        allowDuplicate: activeSearch != null,
      );
      return;
    default:
      return;
  }
}

Future<void> handleAddQuickSearch() async {
  SearchConfig? originalConfig;
  if (styleSetting.actualLayout == LayoutMode.desktop) {
    originalConfig = Get.find<DesktopSearchPageLogic>().currentTabLogic.state.searchConfig;
  }
  if (styleSetting.isInV2Layout) {
    originalConfig = SearchPageMobileV2Logic.current?.state.searchConfig;
  }

  Map<String, dynamic>? result = await Get.dialog(
    EHSearchConfigDialog(quickSearchName: originalConfig?.computeFullKeywords(), searchConfig: originalConfig, type: EHSearchConfigDialogType.add),
  );

  if (result == null) {
    return;
  }

  String quickSearchName = result['quickSearchName'];
  SearchConfig searchConfig = result['searchConfig'];
  quickSearchService.addQuickSearch(quickSearchName, searchConfig);
}
