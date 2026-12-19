import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:jhentai/src/widget/native_uikit_menu.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/setting/download_setting.dart';
import 'package:jhentai/src/utils/string_uril.dart';
import 'package:jhentai/src/widget/eh_alert_dialog.dart';

import '../../../../service/log.dart';
import '../../../../utils/permission_util.dart';
import '../../../../utils/toast_util.dart';

class ExtraGalleryScanPathPage extends StatelessWidget {
  const ExtraGalleryScanPathPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) => AdaptiveUIKitSettings(
        title: 'extraGalleryScanPath'.tr,
        buildRows: (_) {
          final menu = NativeMenuRows()
            ..item('add',
                title: MaterialLocalizations.of(context).moreButtonTooltip,
                subtitle: 'extraGalleryScanPath'.tr,
                trailingIcon: Icons.add,
                action: _handleAddPath);
          for (final (index, path)
              in downloadSetting.extraGalleryScanPath.indexed) {
            menu.item('path-$index',
                title: path, action: () => _handleDelete(path));
          }
          return menu;
        },
        fallback: _flutterSettings,
      );

  Widget _flutterSettings(BuildContext context) {
    return NativeWindowScaffold(
      scrollsUnderHeader: true,
      appBar: AppBar(
        centerTitle: true,
        title: Text('extraGalleryScanPath'.tr),
        actions: [
          IconButton(onPressed: _handleAddPath, icon: const Icon(Icons.add)),
        ],
      ),
      body: Obx(
        () => Builder(
            builder: (context) => ListView(
                  padding: NativeHeaderInset.paddingOf(
                      context, const EdgeInsets.only(top: 16)),
                  children: downloadSetting.extraGalleryScanPath
                      .map(
                        (path) => ListTile(
                            title: Text(path),
                            onTap: () => _handleDelete(path)),
                      )
                      .toList(),
                )),
      ),
    );
  }

  Future<void> _handleAddPath() async {
    await requestStoragePermission();

    String? newPath;
    try {
      newPath = await FilePicker.platform.getDirectoryPath();
    } on Exception catch (e) {
      log.error('Pick extra path failed', e);
    }
    if (isEmptyOrNull(newPath)) {
      return;
    }

    /// check permission
    if (!checkPermissionForPath(newPath!)) {
      toast('invalidPath'.tr, isShort: false);
      return;
    }

    downloadSetting.addExtraGalleryScanPath(newPath);
  }

  Future<void> _handleDelete(String path) async {
    bool? result = await Get.dialog(EHDialog(title: 'delete'.tr + '?'));

    if (result == true) {
      downloadSetting.removeExtraGalleryScanPath(path);
    }
  }
}
