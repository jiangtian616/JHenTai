import '../../model/search_config.dart';
import '../../routes/routes.dart';
import '../base/base_page_state.dart';

enum WatchedSource { online, local }

class WatchedPageState extends BasePageState {
  @override
  String get route => Routes.watched;

  @override
  SearchConfig searchConfig = SearchConfig(searchType: SearchType.watched);

  WatchedSource source = WatchedSource.online;

  int currentLocalBatchIndex = 0;
}
