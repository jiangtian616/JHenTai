import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:jhentai/src/widget/native_uikit_menu.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../../routes/routes.dart';
import '../../../../setting/style_setting.dart';

class SettingPageListStylePage extends StatelessWidget {
  SettingPageListStylePage({Key? key}) : super(key: key);

  final List<PageListStyleItem> items = [
    PageListStyleItem(
        name: 'home'.tr,
        route: Routes.gallery,
        show: () => styleSetting.isInDesktopLayout),
    PageListStyleItem(
        name: 'home'.tr,
        route: Routes.dashboard,
        show: () =>
            styleSetting.isInMobileLayout || styleSetting.isInTabletLayout),
    PageListStyleItem(
        name: 'search'.tr,
        route: Routes.desktopSearch,
        show: () => styleSetting.isInDesktopLayout),
    PageListStyleItem(
        name: 'search'.tr,
        route: Routes.mobileV2Search,
        show: () =>
            styleSetting.isInMobileLayout || styleSetting.isInTabletLayout),
    PageListStyleItem(
        name: 'popular'.tr, route: Routes.popular, show: () => true),
    PageListStyleItem(
        name: 'ranklist'.tr, route: Routes.ranklist, show: () => true),
    PageListStyleItem(
        name: 'favorite'.tr, route: Routes.favorite, show: () => true),
    PageListStyleItem(
        name: 'watched'.tr, route: Routes.watched, show: () => true),
    PageListStyleItem(
        name: 'history'.tr, route: Routes.history, show: () => true),
  ];

  @override
  Widget build(BuildContext context) => AdaptiveUIKitSettings(
        title: 'pageListStyle'.tr,
        buildRows: (_) {
          final menu = NativeMenuRows();
          for (final item in items.where((item) => item.show())) {
            menu.choose<ListMode?>(
                item.route,
                styleSetting.pageListMode[item.route],
                _choices,
                (value) => styleSetting.savePageListMode(item.route, value),
                title: item.name);
          }
          return menu;
        },
        fallback: _flutterSettings,
      );

  List<(ListMode?, String, bool)> get _choices => [
        (null, 'global'.tr, true),
        for (final mode in const [
          ListMode.flat,
          ListMode.flatWithoutTags,
          ListMode.listWithTags,
          ListMode.listWithoutTags,
          ListMode.waterfallFlowSmall,
          ListMode.waterfallFlowMedium,
          ListMode.waterfallFlowBig,
        ])
          (mode, mode.name.tr, true),
      ];

  Widget _flutterSettings(BuildContext context) {
    return NativeWindowScaffold(
      scrollsUnderHeader: true,
      appBar: AppBar(centerTitle: true, title: Text('pageListStyle'.tr)),
      body: Obx(
        () => Builder(
            builder: (context) => ListView(
                  padding: NativeHeaderInset.paddingOf(
                      context, const EdgeInsets.only(top: 16)),
                  children: items
                      .where((item) => item.show())
                      .map(
                        (item) => ListTile(
                          title: Text(item.name),
                          trailing: DropdownButton<ListMode?>(
                            value: styleSetting.pageListMode[item.route],
                            elevation: 4,
                            alignment: AlignmentDirectional.centerEnd,
                            onChanged: (value) => styleSetting.savePageListMode(
                                item.route, value),
                            items: [
                              for (final (value, label, _) in _choices)
                                DropdownMenuItem(
                                    child: Text(label), value: value),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                )),
      ),
    );
  }
}

class PageListStyleItem {
  final String name;
  final String route;
  final ValueGetter<bool> show;

  const PageListStyleItem(
      {required this.name, required this.route, required this.show});
}
