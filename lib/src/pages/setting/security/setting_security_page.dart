import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/extension/widget_extension.dart';
import 'package:jhentai/src/setting/security_setting.dart';
import 'package:jhentai/src/utils/toast_util.dart';
import 'package:jhentai/src/widget/eh_app_password_setting_dialog.dart';
import 'package:jhentai/src/widget/native_uikit_menu.dart';

class SettingSecurityPage extends StatelessWidget {
  const SettingSecurityPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return AdaptiveUIKitSettings(
      title: 'securitySetting'.tr,
      buildRows: (_) {
        final menu = NativeMenuRows();
        final settings = securitySetting;
        menu.toggle('enableBlurBackgroundApp', settings.enableBlur.value, settings.saveEnableBlur);
        menu.toggle(
          'enablePasswordAuth',
          settings.enablePasswordAuth.value,
          _savePasswordAuth,
          canChange: settings.enablePasswordAuth.value,
        );
        if (settings.supportBiometricAuth) {
          menu.toggle('enableBiometricAuth', settings.enableBiometricAuth.value, settings.saveEnableBiometricAuth);
        }
        menu.toggle('enableAuthOnResume', settings.enableAuthOnResume.value, settings.saveEnableAuthOnResume,
            subtitle: 'enableAuthOnResumeHints'.tr);
        return menu;
      },
      fallback: _flutterSettings,
    );
  }

  Widget _flutterSettings(BuildContext context) {
    return NativeWindowScaffold(
      scrollsUnderHeader: true,
      appBar: AppBar(centerTitle: true, title: Text('securitySetting'.tr)),
      body: Obx(
        () => ListView(
          padding: const EdgeInsets.only(top: 16),
          children: [
            const NativeHeaderBoxInset(),
            if (GetPlatform.isMobile) _buildEnableBlurBackgroundApp(),
            _buildEnablePasswordAuth(),
            if (securitySetting.supportBiometricAuth) _buildEnableBiometricAuth(),
            if (GetPlatform.isMobile) _buildEnableAuthOnResume(),
            if (GetPlatform.isAndroid) _buildHideImagesInAlbum(),
            const NativeSettingsFooter(),
          ],
        ).withListTileTheme(context),
      ),
    );
  }

  Widget _buildEnableBlurBackgroundApp() {
    return SwitchListTile(
      title: Text('enableBlurBackgroundApp'.tr),
      value: securitySetting.enableBlur.value,
      onChanged: securitySetting.saveEnableBlur,
    );
  }

  Widget _buildEnablePasswordAuth() {
    return SwitchListTile(
      title: Text('enablePasswordAuth'.tr),
      value: securitySetting.enablePasswordAuth.value,
      onChanged: _savePasswordAuth,
    );
  }

  Future<void> _savePasswordAuth(bool value) async {
    if (value) {
      final password = await Get.dialog<String>(const EHAppPasswordSettingDialog());
      if (password == null) return;
      await securitySetting.savePassword(password);
      toast('success'.tr);
    }
    await securitySetting.saveEnablePasswordAuth(value);
  }

  Widget _buildEnableBiometricAuth() {
    return SwitchListTile(
      title: Text('enableBiometricAuth'.tr),
      value: securitySetting.enableBiometricAuth.value,
      onChanged: securitySetting.saveEnableBiometricAuth,
    );
  }

  Widget _buildEnableAuthOnResume() {
    return SwitchListTile(
      title: Text('enableAuthOnResume'.tr),
      subtitle: Text('enableAuthOnResumeHints'.tr),
      value: securitySetting.enableAuthOnResume.value,
      onChanged: securitySetting.saveEnableAuthOnResume,
    );
  }

  Widget _buildHideImagesInAlbum() {
    return SwitchListTile(
      title: Text('hideImagesInAlbum'.tr),
      value: securitySetting.hideImagesInAlbum.value,
      onChanged: securitySetting.saveHideImagesInAlbum,
    );
  }
}
