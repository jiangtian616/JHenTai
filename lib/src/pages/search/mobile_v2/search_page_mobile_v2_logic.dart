import 'package:jhentai/src/pages/search/mixin/new_search_argument.dart';
import 'package:jhentai/src/pages/search/mobile_v2/search_page_mobile_v2_state.dart';

import '../../../model/search_config.dart';
import '../../../service/gallery_search_service.dart';
import '../../../setting/preference_setting.dart';
import '../../base/base_page_logic.dart';
import '../mixin/search_page_logic_mixin.dart';
import '../mixin/search_page_state_mixin.dart';

class SearchPageMobileV2Logic extends BasePageLogic with SearchPageLogicMixin {
  @override
  final SearchPageMobileV2State state = SearchPageMobileV2State();

  /// there may be more than one DetailsPages in route stack at same time, eg: tag a link in a comment.
  /// use this param as a 'tag' to get target [DetailsPageLogic] and [DetailsPageState].
  static final List<SearchPageMobileV2Logic> stack = <SearchPageMobileV2Logic>[];

  static SearchPageMobileV2Logic? get current => stack.isEmpty ? null : stack.last;

  SearchPageMobileV2Logic() {
    stack.add(this);
  }

  bool _initializedArguments = false;
  NewSearchArgument? _initialSearch;
  bool get initialSearchPending => _initialSearch != null && !state.hasSearched;

  void initializeRoute(Object? arguments) {
    if (_initializedArguments) return;
    _initializedArguments = true;
    if (arguments is NewSearchArgument) {
      _initialSearch = arguments;
      state.bodyType = SearchPageBodyType.galleries;
    }
  }

  @override
  Future<void> onReady() async {
    await state.searchConfigInitCompleter.future;

    final argument = _initialSearch;
    state.searchConfig = GallerySearchService.resolve(
      state.searchConfig,
      keyword: argument?.keyword,
      behaviour: argument?.keywordSearchBehaviour ?? preferenceSetting.searchBehaviour.value,
      preset: argument?.rewriteSearchConfig,
    );

    if (argument != null) {
      handleClearAndRefresh();
    }
  }

  @override
  void onClose() {
    super.onClose();
    stack.remove(this);
  }

  @override
  Future<void> saveSearchConfig(SearchConfig searchConfig) =>
      GallerySearchService.saveConfig(searchConfigKey, searchConfig.copyWith(keyword: '', tags: []));
}
