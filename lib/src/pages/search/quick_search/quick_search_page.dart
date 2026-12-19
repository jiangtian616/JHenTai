import 'package:flutter/material.dart';
import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/extension/widget_extension.dart';
import 'package:jhentai/src/model/search_config.dart';
import 'package:jhentai/src/service/quick_search_service.dart';
import 'package:jhentai/src/setting/style_setting.dart';
import 'package:jhentai/src/utils/search_util.dart';
import 'package:jhentai/src/utils/native_window_geometry.dart';

/// Scaffold mounts the drawer body during its opening animation and unmounts
/// it after closing, including a drag that is cancelled.
class QuickSearchDrawer extends StatefulWidget {
  const QuickSearchDrawer({super.key});

  @override
  State<QuickSearchDrawer> createState() => _QuickSearchDrawerState();
}

class _QuickSearchDrawerState extends State<QuickSearchDrawer> {
  NativeWindowGeometryController? _controller;
  final _drawerKey = GlobalKey();
  bool _sampling = false;
  bool _visible = false;
  VoidCallback? _afterClose;

  // Observe the actual panel position on frames scheduled by Scaffold, without
  // starting a separate animation or forcing frames while the drawer is idle.
  void _sampleDrawerEdge(Duration _) {
    if (!mounted || !_visible) {
      _sampling = false;
      return;
    }
    final box = _drawerKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.attached && box.hasSize) {
      _controller?.reportQuickSearchDrawerEdge(this, box.localToGlobal(Offset.zero).dx);
    }
    WidgetsBinding.instance.addPostFrameCallback(_sampleDrawerEdge);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = NativeWindowGeometryScope.controllerOf(context);
    final visible = TickerMode.valuesOf(context).enabled;
    if (controller == _controller && visible == _visible) {
      return;
    }
    final previous = _controller;
    _controller = controller;
    _visible = visible;
    WidgetsBinding.instance.addPostFrameCallback((timestamp) {
      if (previous != controller) {
        previous?.setQuickSearchDrawerVisible(this, false);
      }
      if (!mounted || _controller != controller || _visible != visible || controller == null) {
        return;
      }
      controller.setQuickSearchDrawerVisible(this, visible);
      if (visible && !_sampling) {
        _sampling = true;
        _sampleDrawerEdge(timestamp);
      }
    });
  }

  void _selectSearch(SearchConfig config) {
    final drawer = context.findAncestorStateOfType<DrawerControllerState>();
    if (drawer == null) {
      return;
    }
    final source = ModalRoute.of(context);
    _afterClose ??= () {
      if (drawer.mounted && source?.isCurrent == true) {
        newSearch(rewriteSearchConfig: config, forceNewRoute: true);
      }
    };
    drawer.close();
  }

  @override
  void dispose() {
    final controller = _controller;
    final afterClose = _visible ? _afterClose : null;
    // The drawer is removed after its close animation. Release the window
    // mask before navigating, and let the Navigator finish its current frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      controller?.setQuickSearchDrawerVisible(this, false);
      afterClose?.call();
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Drawer(
        key: _drawerKey,
        width: 278 - _trailingRailWidth(context),
        child: MediaQuery.removePadding(
          context: context,
          removeTop: true,
          removeRight: true,
          child: NativeWindowPane(
            trailing: false,
            child: QuickSearchPage(
              inDrawer: true,
              scrollController: quickSearchService.drawerScrollController,
              onSearchSelected: _selectSearch,
            ),
          ),
        ),
      );

  double _trailingRailWidth(BuildContext context) {
    final geometry = NativeWindowGeometryScope.geometryOf(context);
    return geometry?.supportsSystemRail == true && styleSetting.dashboardLiquidGlass.value
        ? geometry!.rightRail?.width ?? 0
        : 0;
  }
}

class QuickSearchPage extends StatelessWidget {
  final bool automaticallyImplyLeading;
  final ScrollController? scrollController;
  final bool inDrawer;
  final ValueChanged<SearchConfig>? onSearchSelected;

  const QuickSearchPage({
    super.key,
    this.automaticallyImplyLeading = false,
    this.scrollController,
    this.inDrawer = false,
    this.onSearchSelected,
  });

  void _selectSearch(SearchConfig config) {
    if (onSearchSelected case final select?) {
      select(config);
    } else {
      newSearch(rewriteSearchConfig: config, forceNewRoute: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    const add = IconButton(icon: Icon(Icons.add_circle_outline, size: 24), onPressed: handleAddQuickSearch);
    return NativeWindowScaffold(
      adaptHeader: automaticallyImplyLeading,
      scrollsUnderHeader: !inDrawer,
      appBar: AppBar(
        centerTitle: true,
        title: Text('quickSearch'.tr),
        automaticallyImplyLeading: automaticallyImplyLeading,
        // The drawer reaches the top edge; keep Add away from the cover camera.
        leading: inDrawer ? add : null,
        actions: inDrawer ? null : const [add],
      ),
      body: GetBuilder<QuickSearchService>(
        builder: (_) {
          List<MapEntry<String, SearchConfig>> entries = quickSearchService.quickSearchConfigs.entries.toList();

          return Builder(
              builder: (context) => ReorderableListView.builder(
                    scrollController: scrollController,
                    itemCount: quickSearchService.quickSearchConfigs.length,
                    onReorderItem: quickSearchService.reOrderQuickSearch,
                    padding: NativeHeaderInset.paddingOf(context, const EdgeInsets.only(bottom: 120)),
                    itemBuilder: (_, int index) => Column(
                      key: Key(entries[index].key),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListTile(
                          dense: true,
                          title: Text(entries[index].key, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                          trailing: IconButton(
                            icon: const Icon(Icons.settings),
                            onPressed: () => quickSearchService.handleUpdateQuickSearch(entries[index]),
                          ).marginOnly(right: GetPlatform.isDesktop ? 24 : 0),
                          onTap: () => _selectSearch(entries[index].value),
                        ),
                        const Divider(thickness: 0.7, height: 2),
                      ],
                    ),
                  ).enableMouseDrag());
        },
      ),
    );
  }
}
