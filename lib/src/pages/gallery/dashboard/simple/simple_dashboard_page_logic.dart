import 'package:jhentai/src/pages/base/base_page_logic.dart';
import 'package:jhentai/src/service/gallery_search_service.dart';
import 'package:jhentai/src/pages/gallery/dashboard/simple/simple_dashboard_page_state.dart';

import '../../../../mixin/scroll_to_top_state_mixin.dart';

class SimpleDashboardPageLogic extends BasePageLogic {
  @override
  bool get useSearchConfig => true;

  @override
  String get searchConfigKey => GallerySearchService.dashboardConfigKey;

  @override
  SimpleDashboardPageState state = SimpleDashboardPageState();

  @override
  Scroll2TopStateMixin get scroll2TopState => state;
}
