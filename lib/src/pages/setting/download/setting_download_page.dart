import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'dart:io' as io;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/config/ui_config.dart';
import 'package:jhentai/src/extension/string_extension.dart';
import 'package:jhentai/src/extension/widget_extension.dart';
import 'package:jhentai/src/service/local_gallery_service.dart';
import 'package:jhentai/src/setting/download_setting.dart';
import 'package:jhentai/src/setting/user_setting.dart';
import 'package:jhentai/src/utils/file_util.dart';
import 'package:jhentai/src/utils/toast_util.dart';
import 'package:jhentai/src/widget/eh_wheel_speed_controller.dart';
import 'package:jhentai/src/widget/loading_state_indicator.dart';
import 'package:path/path.dart';

import '../../../routes/routes.dart';
import '../../../service/archive_download_service.dart';
import '../../../service/gallery_download/gallery_download_service.dart';
import '../../../service/log.dart';
import '../../../utils/permission_util.dart';
import '../../../utils/route_util.dart';
import '../../../widget/eh_download_dialog.dart';
import '../../../widget/native_uikit_menu.dart';

class SettingDownloadPage extends StatefulWidget {
  const SettingDownloadPage({Key? key}) : super(key: key);

  @override
  State<SettingDownloadPage> createState() => _SettingDownloadPageState();
}

class _SettingDownloadPageState extends State<SettingDownloadPage> {
  LoadingState changeDownloadPathState = LoadingState.idle;

  final ScrollController scrollController = ScrollController();

  @override
  void dispose() {
    super.dispose();
    scrollController.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AdaptiveUIKitSettings(title: 'downloadSetting'.tr, buildRows: _nativeRows, fallback: _flutterSettings);
  }

  NativeMenuRows _nativeRows(BuildContext context) {
    final menu = NativeMenuRows();
    final settings = downloadSetting;

    List<(int, String, bool)> numbers(Iterable<int> values) => [
          for (final value in values) (value, '$value', true),
        ];

    void groups(String id, String? current, List<String> groups, ValueChanged<String?> save) {
      const openEditor = (group: null, editor: true);
      menu.choose(
        id,
        (group: current, editor: false),
        [
          ((group: null, editor: false), 'default'.tr, true),
          for (final group in {...groups, if (current != null) current}) ((group: group, editor: false), group, true),
          (openEditor, 'chooseGroup'.tr, true),
        ],
        (choice) {
          if (choice.editor) {
            _chooseDefaultGroup(context, current, groups, save);
          } else {
            save(choice.group);
          }
        },
      );
    }

    menu.item('downloadPath', subtitle: settings.downloadPath.value);
    menu.item('extraGalleryScanPath',
        subtitle: 'extraGalleryScanPathHint'.tr,
        trailingIcon: Icons.keyboard_arrow_right,
        action: () => toRoute(Routes.extraGalleryScanPath));
    menu.toggle('downloadOriginalImageByDefault', settings.downloadOriginalImageByDefault.value, _saveDownloadOriginalImage,
        canChange: userSetting.hasLoggedIn());
    groups('defaultGalleryGroup', settings.defaultGalleryGroup.value, galleryDownloadService.allGroups, settings.saveDefaultGalleryGroup);
    menu.toggle('prioritizeRecentGalleryGroups', settings.prioritizeRecentGalleryGroups.value, settings.savePrioritizeRecentGalleryGroups);
    groups('defaultArchiveGroup', settings.defaultArchiveGroup.value, archiveDownloadService.allGroups, settings.saveDefaultArchiveGroup);
    menu.item('archiveBotSettings',
        subtitle: 'archiveBotSettingsHint'.tr, trailingIcon: Icons.keyboard_arrow_right, action: () => toRoute(Routes.archiveBotSettings));
    menu.choose(
        'downloadTaskConcurrency', settings.downloadTaskConcurrency.value, numbers([2, 4, 6, 8, 10]), settings.saveDownloadTaskConcurrency);
    menu.choose(
      'speedLimit',
      settings.maximum.value,
      [
        for (final value in [1, 2, 3, 5, 10, 99]) (value, '$value ${'images'.tr}', true)
      ],
      settings.saveMaximum,
      subtitle: 'speedLimitHint'.tr,
    );
    menu.choose(
      'speedLimitPeriod',
      settings.period.value.inSeconds,
      [
        for (final value in [1, 2, 3]) (value, '${value}s', true)
      ],
      (value) => settings.savePeriod(Duration(seconds: value)),
      title: '${'speedLimit'.tr} (${'per'.tr})',
    );
    menu.toggle(
      'downloadAllGalleriesOfSamePriority',
      settings.downloadAllGalleriesOfSamePriority.value,
      settings.saveDownloadAllGalleriesOfSamePriority,
      subtitle: '${'downloadAllGalleriesOfSamePriorityHint'.tr} | ${'needRestart'.tr}',
    );
    menu.toggle('useJH2UpdateGallery', settings.useJH2UpdateGallery.value, settings.saveUseJH2UpdateGallery);
    menu.choose(
      'archiveDownloadIsolateCount',
      settings.archiveDownloadIsolateCount.value,
      numbers(Iterable<int>.generate(10, (i) => i + 1)),
      settings.saveArchiveDownloadIsolateCount,
      subtitle: 'archiveDownloadIsolateCountHint'.tr,
    );
    menu.toggle(
        'manageArchiveDownloadConcurrency', settings.manageArchiveDownloadConcurrency.value, settings.saveManageArchiveDownloadConcurrency,
        subtitle: 'manageArchiveDownloadConcurrencyHint'.tr);
    menu.toggle(
        'deleteArchiveFileAfterDownload', settings.deleteArchiveFileAfterDownload.value, settings.saveDeleteArchiveFileAfterDownload);
    menu.item('restoreDownloadTasks', subtitle: 'restoreDownloadTasksHint'.tr, action: _restore);
    menu.toggle('restoreTasksAutomatically', settings.restoreTasksAutomatically.value, settings.saveRestoreTasksAutomatically,
        subtitle: 'restoreTasksAutomaticallyHint'.tr);
    return menu;
  }

  Widget _flutterSettings(BuildContext context) {
    return NativeWindowScaffold(
      scrollsUnderHeader: true,
      appBar: AppBar(centerTitle: true, title: Text('downloadSetting'.tr)),
      body: Obx(
        () => EHWheelSpeedController(
          controller: scrollController,
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.only(top: 16),
            children: [
              const NativeHeaderBoxInset(),
              _buildDownloadPath(),
              if (!GetPlatform.isIOS) _buildResetDownloadPath(),
              _buildExtraGalleryScanPath(),
              if (GetPlatform.isDesktop) _buildSingleImageSavePath(),
              _buildDownloadOriginalImage(),
              _buildDefaultGalleryGroup(context),
              _buildPrioritizeRecentGalleryGroups(),
              _buildDefaultArchiveGroup(context),
              _buildArchiveBotSettings(),
              _buildDownloadConcurrency(),
              _buildSpeedLimit(context),
              _buildDownloadAllGalleriesOfSamePriority(),
              _buildUseJH2UpdateGallery(),
              _buildArchiveDownloadIsolateCount(),
              _buildManageArchiveDownloadConcurrency(),
              _buildDeleteArchiveFileAfterDownload(),
              _buildRestore(),
              _buildRestoreTasksAutomatically(),
              const NativeSettingsFooter(),
            ],
          ).withListTileTheme(context),
        ),
      ),
    );
  }

  Widget _buildDownloadPath() {
    return ListTile(
      title: Text('downloadPath'.tr),
      subtitle: Text(downloadSetting.downloadPath.value.breakWord),
      trailing: changeDownloadPathState == LoadingState.loading ? const CupertinoActivityIndicator() : null,
      onTap: () {
        if (!GetPlatform.isIOS) {
          toast('changeDownloadPathHint'.tr, isShort: false);
        }
      },
      onLongPress: _handleChangeDownloadPath,
    );
  }

  Widget _buildResetDownloadPath() {
    return ListTile(
      title: Text('resetDownloadPath'.tr),
      subtitle: Text('longPress2Reset'.tr),
      onLongPress: _handleResetDownloadPath,
    );
  }

  Widget _buildExtraGalleryScanPath() {
    return ListTile(
      title: Text('extraGalleryScanPath'.tr),
      subtitle: Text('extraGalleryScanPathHint'.tr),
      trailing: const Icon(Icons.keyboard_arrow_right),
      onTap: () => toRoute(Routes.extraGalleryScanPath),
    );
  }

  Widget _buildSingleImageSavePath() {
    return ListTile(
      title: Text('singleImageSavePath'.tr),
      subtitle: Text(downloadSetting.singleImageSavePath.value.breakWord),
      trailing: GetPlatform.isMacOS ? null : const Icon(Icons.keyboard_arrow_right),
      onTap: GetPlatform.isMacOS ? null : _handleChangeSingleImageSavePath,
    );
  }

  Widget _buildDownloadOriginalImage() {
    return SwitchListTile(
      title: Text('downloadOriginalImageByDefault'.tr),
      value: downloadSetting.downloadOriginalImageByDefault.value,
      onChanged: _saveDownloadOriginalImage,
    );
  }

  void _saveDownloadOriginalImage(bool value) {
    if (!userSetting.hasLoggedIn()) {
      toast('needLoginToOperate'.tr);
      return;
    }
    downloadSetting.saveDownloadOriginalImageByDefault(value);
  }

  Future<void> _chooseDefaultGroup(BuildContext context, String? current, List<String> groups, ValueChanged<String?> save) async {
    final result = await showDialog<({String group, bool downloadOriginalImage})>(
      context: context,
      builder: (_) => EHDownloadDialog(title: 'chooseGroup'.tr, currentGroup: current, candidates: groups),
    );
    if (result != null) save(result.group);
  }

  Widget _buildDefaultGalleryGroup(BuildContext context) {
    return ListTile(
      title: Text('defaultGalleryGroup'.tr),
      subtitle: Text('longPress2Reset'.tr),
      trailing: Text(downloadSetting.defaultGalleryGroup.value ?? '', style: UIConfig.settingPageListTileTrailingTextStyle(context)),
      onTap: () => _chooseDefaultGroup(
          context, downloadSetting.defaultGalleryGroup.value, galleryDownloadService.allGroups, downloadSetting.saveDefaultGalleryGroup),
      onLongPress: () {
        downloadSetting.saveDefaultGalleryGroup(null);
      },
    ).marginOnly(right: 12);
  }

  Widget _buildDefaultArchiveGroup(BuildContext context) {
    return ListTile(
        title: Text('defaultArchiveGroup'.tr),
        subtitle: Text('longPress2Reset'.tr),
        trailing: Text(downloadSetting.defaultArchiveGroup.value ?? '', style: UIConfig.settingPageListTileTrailingTextStyle(context)),
        onTap: () => _chooseDefaultGroup(
            context, downloadSetting.defaultArchiveGroup.value, archiveDownloadService.allGroups, downloadSetting.saveDefaultArchiveGroup),
        onLongPress: () {
          downloadSetting.saveDefaultArchiveGroup(null);
        }).marginOnly(right: 12);
  }

  Widget _buildPrioritizeRecentGalleryGroups() {
    return SwitchListTile(
      title: Text('prioritizeRecentGalleryGroups'.tr),
      value: downloadSetting.prioritizeRecentGalleryGroups.value,
      onChanged: downloadSetting.savePrioritizeRecentGalleryGroups,
    );
  }

  Widget _buildDownloadConcurrency() {
    return ListTile(
      title: Text('downloadTaskConcurrency'.tr),
      trailing: DropdownButton<int>(
        value: downloadSetting.downloadTaskConcurrency.value,
        elevation: 4,
        onChanged: (int? newValue) => downloadSetting.saveDownloadTaskConcurrency(newValue!),
        items: const [
          DropdownMenuItem(child: Text('2'), value: 2),
          DropdownMenuItem(child: Text('4'), value: 4),
          DropdownMenuItem(child: Text('6'), value: 6),
          DropdownMenuItem(child: Text('8'), value: 8),
          DropdownMenuItem(child: Text('10'), value: 10),
        ],
      ),
    );
  }

  Widget _buildArchiveBotSettings() {
    return ListTile(
      title: Text('archiveBotSettings'.tr),
      subtitle: Text('archiveBotSettingsHint'.tr),
      trailing: const Icon(Icons.keyboard_arrow_right),
      onTap: () => toRoute(Routes.archiveBotSettings),
    );
  }

  Widget _buildSpeedLimit(BuildContext context) {
    return ListTile(
      title: Text('speedLimit'.tr),
      subtitle: Text('speedLimitHint'.tr),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          DropdownButton<int>(
            value: downloadSetting.maximum.value,
            elevation: 4,
            alignment: AlignmentDirectional.bottomEnd,
            onChanged: (int? newValue) {
              downloadSetting.saveMaximum(newValue!);
            },
            items: const [
              DropdownMenuItem(child: Text('1'), value: 1),
              DropdownMenuItem(child: Text('2'), value: 2),
              DropdownMenuItem(child: Text('3'), value: 3),
              DropdownMenuItem(child: Text('5'), value: 5),
              DropdownMenuItem(child: Text('10'), value: 10),
              DropdownMenuItem(child: Text('99'), value: 99),
            ],
          ),
          Text('${'images'.tr} ${'per'.tr}', style: UIConfig.settingPageListTileTrailingTextStyle(context)).marginSymmetric(horizontal: 8),
          DropdownButton<Duration>(
            value: downloadSetting.period.value,
            elevation: 4,
            alignment: AlignmentDirectional.bottomEnd,
            onChanged: (Duration? newValue) => downloadSetting.savePeriod(newValue!),
            items: const [
              DropdownMenuItem(child: Text('1s'), value: Duration(seconds: 1)),
              DropdownMenuItem(child: Text('2s'), value: Duration(seconds: 2)),
              DropdownMenuItem(child: Text('3s'), value: Duration(seconds: 3)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDownloadAllGalleriesOfSamePriority() {
    return SwitchListTile(
      title: Text('downloadAllGalleriesOfSamePriority'.tr),
      subtitle: Text('${'downloadAllGalleriesOfSamePriorityHint'.tr} | ${'needRestart'.tr}'),
      value: downloadSetting.downloadAllGalleriesOfSamePriority.value,
      onChanged: downloadSetting.saveDownloadAllGalleriesOfSamePriority,
    );
  }

  Widget _buildUseJH2UpdateGallery() {
    return SwitchListTile(
      title: Text('useJH2UpdateGallery'.tr),
      value: downloadSetting.useJH2UpdateGallery.value,
      onChanged: downloadSetting.saveUseJH2UpdateGallery,
    );
  }

  Widget _buildArchiveDownloadIsolateCount() {
    return ListTile(
      title: Text('archiveDownloadIsolateCount'.tr),
      subtitle: Text('archiveDownloadIsolateCountHint'.tr),
      trailing: DropdownButton<int>(
        value: downloadSetting.archiveDownloadIsolateCount.value,
        elevation: 4,
        onChanged: (int? newValue) => downloadSetting.saveArchiveDownloadIsolateCount(newValue!),
        items: const [
          DropdownMenuItem(child: Text('1'), value: 1),
          DropdownMenuItem(child: Text('2'), value: 2),
          DropdownMenuItem(child: Text('3'), value: 3),
          DropdownMenuItem(child: Text('4'), value: 4),
          DropdownMenuItem(child: Text('5'), value: 5),
          DropdownMenuItem(child: Text('6'), value: 6),
          DropdownMenuItem(child: Text('7'), value: 7),
          DropdownMenuItem(child: Text('8'), value: 8),
          DropdownMenuItem(child: Text('9'), value: 9),
          DropdownMenuItem(child: Text('10'), value: 10),
        ],
      ),
    );
  }

  Widget _buildManageArchiveDownloadConcurrency() {
    return SwitchListTile(
      title: Text('manageArchiveDownloadConcurrency'.tr),
      subtitle: Text('manageArchiveDownloadConcurrencyHint'.tr),
      value: downloadSetting.manageArchiveDownloadConcurrency.value,
      onChanged: downloadSetting.saveManageArchiveDownloadConcurrency,
    );
  }

  Widget _buildDeleteArchiveFileAfterDownload() {
    return SwitchListTile(
      title: Text('deleteArchiveFileAfterDownload'.tr),
      value: downloadSetting.deleteArchiveFileAfterDownload.value,
      onChanged: downloadSetting.saveDeleteArchiveFileAfterDownload,
    );
  }

  Widget _buildRestore() {
    return ListTile(
      title: Text('restoreDownloadTasks'.tr),
      subtitle: Text('restoreDownloadTasksHint'.tr),
      onTap: _restore,
    );
  }

  Widget _buildRestoreTasksAutomatically() {
    return SwitchListTile(
      title: Text('restoreTasksAutomatically'.tr),
      subtitle: Text('restoreTasksAutomaticallyHint'.tr),
      value: downloadSetting.restoreTasksAutomatically.value,
      onChanged: downloadSetting.saveRestoreTasksAutomatically,
    );
  }

  Future<void> _handleChangeDownloadPath({String? newDownloadPath}) async {
    if (changeDownloadPathState == LoadingState.loading) {
      return;
    }

    if (GetPlatform.isIOS) {
      return;
    }

    await requestStoragePermission();

    String oldDownloadPath = downloadSetting.downloadPath.value;

    /// choose new download path
    try {
      newDownloadPath ??= await FilePicker.platform.getDirectoryPath();
    } on Exception catch (e) {
      log.error('Pick download path failed', e);
    }

    if (newDownloadPath == null || newDownloadPath == oldDownloadPath) {
      return;
    }

    /// check permission
    if (!checkPermissionForPath(newDownloadPath)) {
      toast('invalidPath'.tr, isShort: false);
      return;
    }

    setState(() => changeDownloadPathState = LoadingState.loading);

    try {
      await Future.wait([
        galleryDownloadService.pauseAllDownloadGallery(),
        archiveDownloadService.pauseAllDownloadArchive(),
      ]);

      try {
        await _copyOldFiles(oldDownloadPath, newDownloadPath);
      } on Exception catch (e) {
        log.error('Copy files failed!', e);
        log.uploadError(e, extraInfos: {'oldDownloadPath': oldDownloadPath, 'newDownloadPath': newDownloadPath});
        toast('internalError'.tr);
      }

      downloadSetting.saveDownloadPath(newDownloadPath);

      /// to be compatible with the previous version, update the database.
      await galleryDownloadService.updateImagePathAfterDownloadPathChanged();

      await localGalleryService.refreshLocalGalleries();
    } on Exception catch (e) {
      log.error('_handleChangeDownloadPath failed!', e);
      log.uploadError(e);
      toast('internalError'.tr);
    } finally {
      setState(() => changeDownloadPathState = LoadingState.idle);
    }
  }

  Future<void> _handleResetDownloadPath() {
    return _handleChangeDownloadPath(newDownloadPath: downloadSetting.defaultDownloadPath);
  }

  Future<void> _copyOldFiles(String oldDownloadPath, String newDownloadPath) async {
    io.Directory oldDownloadDir = io.Directory(oldDownloadPath);
    List<io.FileSystemEntity> oldEntities = oldDownloadDir.listSync(recursive: true);
    List<io.Directory> oldDirs = oldEntities.whereType<io.Directory>().toList();
    List<io.File> oldFiles = oldEntities.whereType<io.File>().toList();

    List<Future> futures = [];

    /// copy directories first
    for (io.Directory oldDir in oldDirs) {
      if (FileUtil.isJHenTaiGalleryDirectory(oldDir)) {
        io.Directory newDir = io.Directory(join(newDownloadPath, relative(oldDir.path, from: oldDownloadPath)));
        futures.add(newDir.create(recursive: true));
      }
    }
    await Future.wait(futures);
    futures.clear();

    /// then copy files
    for (io.File oldFile in oldFiles) {
      if (FileUtil.isJHenTaiFile(oldFile)) {
        futures.add(oldFile.copy(join(newDownloadPath, relative(oldFile.path, from: oldDownloadPath))));
      }
    }
    await Future.wait(futures);
  }

  Future<void> _handleChangeSingleImageSavePath() async {
    String oldPath = downloadSetting.singleImageSavePath.value;
    String? newPath;

    /// choose new path
    try {
      newPath = await FilePicker.platform.getDirectoryPath();
    } on Exception catch (e) {
      log.error('Pick single image save path failed', e);
    }

    if (newPath == null || newPath == oldPath) {
      return;
    }

    /// check permission
    if (!checkPermissionForPath(newPath)) {
      toast('invalidPath'.tr, isShort: false);
      return;
    }

    downloadSetting.saveSingleImageSavePath(newPath);
  }

  Future<void> _restore() async {
    log.info('Restore download task.');

    int restoredGalleryCount = await galleryDownloadService.restoreTasks();
    int restoredArchiveCount = await archiveDownloadService.restoreTasks();

    toast(
      '${'restoredGalleryCount'.tr}: $restoredGalleryCount\n${'restoredArchiveCount'.tr}: $restoredArchiveCount',
      isShort: false,
    );
  }
}
