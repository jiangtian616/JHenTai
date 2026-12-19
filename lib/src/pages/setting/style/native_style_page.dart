part of 'setting_style_page.dart';

NativeMenuRows _nativeStyleRows(BuildContext _) {
  final menu = NativeMenuRows();
  void link(String key, String route) => menu.item(key, trailingIcon: Icons.keyboard_arrow_right, action: () => toRoute(route));

  void columns(String key, int? value, ValueChanged<int?> save) => menu.choose<int?>(
        key,
        value,
        [(null, 'auto'.tr, true), for (var i = 2; i <= 6; i++) (i, i.toString().tr, true)],
        save,
      );

  menu.choose<ThemeMode>(
      'themeMode',
      styleSetting.themeMode.value,
      [
        (ThemeMode.light, 'light'.tr, true),
        (ThemeMode.dark, 'dark'.tr, true),
        (ThemeMode.system, 'followSystem'.tr, true),
      ],
      styleSetting.saveThemeMode);
  link('themeColor', Routes.themeColor);
  menu.toggle('pureBlackBackground', styleSetting.pureBlackBackground.value, styleSetting.savePureBlackBackground,
      subtitle: 'pureBlackBackgroundDescription'.tr);
  menu.choose<ListMode>(
    'listStyle',
    styleSetting.listMode.value,
    [
      for (final mode in [
        ListMode.flat,
        ListMode.flatWithoutTags,
        ListMode.listWithTags,
        ListMode.listWithoutTags,
        ListMode.waterfallFlowSmall,
        ListMode.waterfallFlowMedium,
        ListMode.waterfallFlowBig,
      ])
        (mode, mode.name.tr, true),
    ],
    styleSetting.saveListMode,
  );
  if (styleSetting.isInWaterFlowListMode) {
    columns(
        'crossAxisCountInWaterFallFlow', styleSetting.crossAxisCountInWaterFallFlow.value, styleSetting.saveCrossAxisCountInWaterFallFlow);
  }
  link('pageListStyle', Routes.pageListStyle);
  columns('crossAxisCountInGridDownloadPageForGroup', styleSetting.crossAxisCountInGridDownloadPageForGroup.value,
      styleSetting.saveCrossAxisCountInGridDownloadPageForGroup);
  columns('crossAxisCountInGridDownloadPageForGallery', styleSetting.crossAxisCountInGridDownloadPageForGallery.value,
      styleSetting.saveCrossAxisCountInGridDownloadPageForGallery);
  columns('crossAxisCountInDetailPage', styleSetting.crossAxisCountInDetailPage.value, styleSetting.saveCrossAxisCountInDetailPage);
  if (!styleSetting.isInWaterFlowListMode) {
    menu.toggle('moveCover2RightSide', styleSetting.moveCover2RightSide.value, styleSetting.saveMoveCover2RightSide,
        subtitle: 'needRestart'.tr);
  }
  if (!NativeBrowseService.isActive) {
    menu.choose<LayoutMode>(
      'layoutMode',
      styleSetting.layout.value,
      [for (final layout in JHLayout.allLayouts) (layout.mode, layout.name, layout.isSupported())],
      styleSetting.saveLayoutMode,
      subtitle: JHLayout.allLayouts.firstWhere((layout) => layout.mode == styleSetting.layout.value).desc,
    );
  }
  menu.toggle('dashboardLiquidGlass', styleSetting.dashboardLiquidGlass.value, styleSetting.saveDashboardLiquidGlass,
      subtitle: 'dashboardLiquidGlassDescription'.tr);
  return menu;
}
