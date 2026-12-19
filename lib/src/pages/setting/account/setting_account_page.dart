import 'package:flutter/material.dart';
import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/config/ui_config.dart';
import 'package:jhentai/src/extension/widget_extension.dart';
import 'package:jhentai/src/setting/user_setting.dart';
import '../../../routes/routes.dart';
import '../../../utils/route_util.dart';
import '../../../network/eh_request.dart';
import '../../../widget/eh_alert_dialog.dart';
import '../../../widget/native_uikit_menu.dart';

class SettingAccountPage extends StatelessWidget {
  const SettingAccountPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return AdaptiveUIKitSettings(
      title: 'accountSetting'.tr,
      buildRows: (_) {
        final menu = NativeMenuRows();
        if (userSetting.hasLoggedIn()) {
          menu.item('logout', title: _accountName, trailingIcon: Icons.logout, action: _logout);
          menu.item('showCookie', trailingIcon: Icons.keyboard_arrow_right, action: () => toRoute(Routes.cookie));
        } else {
          menu.item('login', trailingIcon: Icons.keyboard_arrow_right, action: () => toRoute(Routes.login));
        }
        return menu;
      },
      fallback: _flutterSettings,
    );
  }

  Widget _flutterSettings(BuildContext context) {
    return NativeWindowScaffold(
      scrollsUnderHeader: true,
      appBar: AppBar(centerTitle: true, title: Text('accountSetting'.tr)),
      body: Obx(
        () => ListView(
          padding: const EdgeInsets.only(top: 12),
          children: [
            const NativeHeaderBoxInset(),
            if (!userSetting.hasLoggedIn()) _buildLogin(),
            if (userSetting.hasLoggedIn()) ...[
              _buildLogout(context).marginOnly(bottom: 12),
              _buildCookiePage(),
            ],
            const NativeSettingsFooter(),
          ],
        ).withListTileTheme(context),
      ),
    );
  }

  Widget _buildLogin() {
    return ListTile(
      title: Text('login'.tr),
      trailing: IconButton(onPressed: () => toRoute(Routes.login), icon: const Icon(Icons.keyboard_arrow_right)),
      onTap: () => toRoute(Routes.login),
    );
  }

  Widget _buildLogout(BuildContext context) {
    return ListTile(
      title: Text(_accountName),
      onTap: _logout,
      trailing: IconButton(
        icon: const Icon(Icons.logout),
        color: UIConfig.alertColor(context),
        onPressed: _logout,
      ),
    );
  }

  String get _accountName => '${'youHaveLoggedInAs'.tr}${userSetting.nickName.value ?? userSetting.userName.value!}';

  Future<void> _logout() async {
    if (await Get.dialog<bool>(EHDialog(title: '${'logout'.tr} ?')) == true) {
      await ehRequest.requestLogout();
    }
  }

  Widget _buildCookiePage() {
    return ListTile(
      title: Text('showCookie'.tr),
      trailing: const Icon(Icons.keyboard_arrow_right),
      onTap: () => toRoute(Routes.cookie),
    );
  }
}
