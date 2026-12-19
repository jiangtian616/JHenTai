import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/routes/routes.dart';
import '../../service/native_browse_service.dart';
import '../../setting/style_setting.dart';
import '../../setting/user_setting.dart';
import '../../utils/native_window_geometry.dart';
import '../../utils/route_util.dart';
import '../../widget/native_glass_rail.dart';
import '../../widget/native_uikit_menu.dart';
import '../../widget/native_window_scaffold.dart';
import '../layout/mobile_v2/notification/tap_menu_button_notification.dart';

class SettingPage extends StatelessWidget {
  final bool showMenuButton;

  const SettingPage({Key? key, this.showMenuButton = false}) : super(key: key);

  static const _entries = [
    (label: 'account', route: Routes.settingAccount, icon: Icons.account_circle, symbol: 'person.crop.circle.fill'),
    (label: 'EH', route: Routes.settingEH, icon: Icons.mood, symbol: 'face.smiling.fill'),
    (label: 'style', route: Routes.settingStyle, icon: Icons.style, symbol: 'paintpalette.fill'),
    (label: 'read', route: Routes.settingRead, icon: Icons.local_library, symbol: 'book.fill'),
    (label: 'preference', route: Routes.settingPreference, icon: Icons.stars, symbol: 'star.fill'),
    (label: 'network', route: Routes.settingNetwork, icon: Icons.wifi, symbol: 'wifi'),
    (label: 'download', route: Routes.settingDownload, icon: Icons.download, symbol: 'arrow.down.circle.fill'),
    (label: 'performance', route: Routes.settingPerformance, icon: Icons.electric_bolt, symbol: 'bolt.fill'),
    (label: 'mouseWheel', route: Routes.settingMouseWheel, icon: Icons.mouse, symbol: 'computermouse.fill'),
    (label: 'advanced', route: Routes.settingAdvanced, icon: Icons.settings_suggest, symbol: 'gearshape.fill'),
    (label: 'security', route: Routes.settingSecurity, icon: Icons.security, symbol: 'lock.shield.fill'),
    (label: 'about', route: Routes.settingAbout, icon: Icons.info, symbol: 'info.circle.fill'),
  ];

  @override
  Widget build(BuildContext context) {
    final window = NativeWindowGeometryScope.controllerOf(context)?.value;
    void openMenu() => TapMenuButtonNotification().dispatch(context);
    final localizations = MaterialLocalizations.of(context);
    final canGoBack = !showMenuButton && !NativeBrowseService.isActive && ModalRoute.of(context)?.impliesAppBarDismissal == true;
    void back() => Navigator.maybePop(context);
    return Obx(() {
      final glass = styleSetting.dashboardLiquidGlass.value;
      final loggedIn = userSetting.hasLoggedIn();
      final entries = _entries.where((entry) => entry.route != Routes.settingEH || loggedIn).toList();
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS && glass &&
          window?.isDuoDevice == true && window?.supportsLiquidGlass == true) {
        return NativeGlassRail(
          buttons: [
            if (canGoBack) GlassRailButton('back', 'chevron.left', localizations.backButtonTooltip, back, icon: Icons.arrow_back_ios_new),
          ],
          builder: (context, useRail) => NativeUIKitMenu(
            title: 'setting'.tr,
            rows: [
              for (final entry in entries) {'id': entry.route, 'title': entry.label.tr, 'symbol': entry.symbol},
            ],
            select: (id) => toRoute(id),
            leadingAction: showMenuButton ? openMenu : (canGoBack && !useRail ? back : null),
            leadingLabel: showMenuButton ? localizations.openAppDrawerTooltip : localizations.backButtonTooltip,
            leadingSymbol: showMenuButton ? 'line.3.horizontal' : 'chevron.left',
            leadingIcon: showMenuButton ? Icons.menu : Icons.arrow_back_ios_new,
            topSpacing: 12,
          ),
        );
      }
      return NativeWindowScaffold(
        scrollsUnderHeader: true,
        appBar: AppBar(
          centerTitle: true,
          title: Text('setting'.tr),
          leading: showMenuButton ? IconButton(icon: const Icon(Icons.menu, size: 20), onPressed: openMenu) : null,
        ),
        body: Builder(builder: (context) => ListView(
          padding: NativeHeaderInset.paddingOf(context, const EdgeInsets.only(top: 12)),
          children: [
            for (final entry in entries)
              ListTile(leading: Icon(entry.icon), title: Text(entry.label.tr), onTap: () => toRoute(entry.route)),
            const NativeSettingsFooter(),
          ],
        )),
      );
    });
  }
}
