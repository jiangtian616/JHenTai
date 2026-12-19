import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:jhentai/src/widget/native_uikit_menu.dart';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:jhentai/src/enum/config_type_enum.dart';
import 'package:jhentai/src/extension/dio_exception_extension.dart';
import 'package:jhentai/src/extension/widget_extension.dart';
import 'package:jhentai/src/network/jh_request.dart';
import 'package:jhentai/src/service/cloud_service.dart';
import 'package:jhentai/src/setting/user_setting.dart';
import 'package:jhentai/src/service/log.dart';
import 'package:jhentai/src/utils/snack_util.dart';
import 'package:jhentai/src/utils/toast_util.dart';
import 'package:jhentai/src/widget/eh_config_type_select_dialog.dart';
import 'package:jhentai/src/widget/eh_context_menu.dart';
import 'package:jhentai/src/widget/loading_state_indicator.dart';

import '../../../../config/ui_config.dart';
import '../../../../model/config.dart';
import '../../../../utils/jh_spider_parser.dart';
import '../../../../utils/permission_util.dart';

class ConfigSyncPage extends StatefulWidget {
  const ConfigSyncPage({super.key});

  @override
  State<ConfigSyncPage> createState() => _ConfigSyncPageState();
}

class _ConfigSyncPageState extends State<ConfigSyncPage> {
  LoadingState _loadingState = LoadingState.idle;
  List<CloudConfig> configs = [];

  @override
  void initState() {
    _refresh();
    super.initState();
  }

  @override
  Widget build(BuildContext context) => AdaptiveUIKitSettings(
        title: 'configSync'.tr,
        buildRows: (context) {
          final menu = NativeMenuRows();
          if (userSetting.hasLoggedIn()) {
            menu.item('upload2cloud',
                trailingIcon: Icons.upload, action: () => _showUpload(context));
          }
          if (_loadingState == LoadingState.error) {
            menu.item('retry', action: _refresh);
          } else if (_loadingState == LoadingState.success && configs.isEmpty) {
            menu.item('noData');
          }
          for (final (index, config) in configs.indexed) {
            final date = DateFormat('yyyy-MM-dd HH:mm:ss').format(config.ctime);
            menu.item('config-$index',
                title: config.type.name.tr,
                subtitle: 'v${config.version} · $date\n${config.shareCode}',
                trailingIcon: Icons.more_horiz,
                action: () => _handleTapConfig(context, config));
          }
          return menu;
        },
        fallback: _flutterSettings,
      );

  Widget _flutterSettings(BuildContext context) {
    return NativeWindowScaffold(
      scrollsUnderHeader: true,
      appBar: AppBar(centerTitle: true, title: Text('configSync'.tr)),
      body: LoadingStateIndicator(
        loadingState: _loadingState,
        successWidgetBuilder: () => configs.isEmpty
            ? Center(
                child: Text('noData'.tr, style: const TextStyle(fontSize: 16)))
            : Builder(
                builder: (context) => ListView(
                      padding: NativeHeaderInset.paddingOf(
                          context, const EdgeInsets.only(top: 16)),
                      children: configs
                          .mapIndexed(
                            (index, config) => GestureDetector(
                              onLongPressStart: (details) => _handleTapConfig(
                                  context, config,
                                  position: details.globalPosition),
                              onSecondaryTapDown: (details) => _handleTapConfig(
                                  context, config,
                                  position: details.globalPosition),
                              child: ListTile(
                                titleAlignment: ListTileTitleAlignment.center,
                                leading:
                                    Text((configs.length - index).toString()),
                                isThreeLine: true,
                                title: Text(config.type.name.tr),
                                subtitle: Text(
                                    'v${config.version}\n${config.shareCode}'),
                                trailing: Text(DateFormat('yyyy-MM-dd HH:mm:ss')
                                    .format(config.ctime)),
                              ),
                            ),
                          )
                          .toList(),
                    ).withListTileTheme(context)),
        errorTapCallback: _refresh,
      ),
      floatingActionButton: userSetting.hasLoggedIn()
          ? _buildFloatingActionButton(context)
          : null,
    );
  }

  Widget _buildFloatingActionButton(BuildContext context) {
    return FloatingActionButton(
      child: const Icon(Icons.upload),
      onPressed: () => _showUpload(context),
    );
  }

  Future<void> _showUpload(BuildContext context) async {
    if (_loadingState == LoadingState.loading) {
      return;
    }

    final result = await showDialog<List<CloudConfigTypeEnum>>(
      context: context,
      builder: (_) => EHConfigTypeSelectDialog(title: '${'upload2cloud'.tr}?'),
    );
    if (mounted && result != null && result.isNotEmpty) {
      _uploadConfig(result);
    }
  }

  Future<void> _refresh() async {
    if (_loadingState == LoadingState.loading) {
      return;
    }

    if (!userSetting.hasLoggedIn()) {
      setStateSafely(() => _loadingState = LoadingState.success);
      return;
    }

    setStateSafely(() => _loadingState = LoadingState.loading);

    try {
      List<CloudConfig> configs =
          await jhRequest.requestListConfig<List<CloudConfig>>(
              parser: JHResponseParser.listConfigApi2Configs);
      setStateSafely(() {
        this.configs = configs;
        _loadingState = LoadingState.success;
      });
    } on DioException catch (e) {
      log.error('requestListConfig error: $e');
      snack('failed'.tr, e.errorMsg ?? '');
      setStateSafely(() => _loadingState = LoadingState.error);
    } catch (e) {
      log.error('requestListConfig error: $e');
      snack('failed'.tr, e.toString());
      setStateSafely(() {
        _loadingState = LoadingState.error;
      });
    }
  }

  Future<void> _handleTapConfig(BuildContext context, CloudConfig config,
      {Offset? position}) async {
    showEHContextMenu(
      context,
      position: position,
      actions: [
        EHContextMenuAction(
          text: 'copyShareCode'.tr,
          onTap: () {
            Clipboard.setData(ClipboardData(text: config.shareCode));
            toast('hasCopiedToClipboard'.tr);
          },
        ),
        EHContextMenuAction(
          text: 'download'.tr,
          onTap: () => _downloadConfig(config),
        ),
        EHContextMenuAction(
          text: 'import'.tr,
          onTap: () => _importConfig(config),
        ),
        EHContextMenuAction(
          text: 'delete'.tr,
          color: UIConfig.alertColor(context),
          onTap: () => _deleteConfig(config),
        ),
      ],
    );
  }

  Future<void> _downloadConfig(CloudConfig config) async {
    await requestStoragePermission();

    String? path;
    try {
      path = await FilePicker.platform.getDirectoryPath();
    } on Exception catch (e) {
      log.error('Pick download config path failed', e);
    }

    if (path == null) {
      return;
    }

    if (!checkPermissionForPath(path)) {
      toast('invalidPath'.tr, isShort: false);
      return;
    }

    String fileName =
        '${config.type.name.tr}_${config.version}_${config.shareCode}.json';
    File file = File('$path/$fileName');
    if (!await file.exists()) {
      await file.create(recursive: true);
    }
    await file.writeAsString(config.config);
    toast('success'.tr);
  }

  Future<void> _importConfig(CloudConfig config) async {
    try {
      await cloudConfigService.importConfig(config);
      toast('success'.tr);
    } on Exception catch (e) {
      log.error('importConfig error: $e');
      toast('failed'.tr);
    }
  }

  Future<void> _deleteConfig(CloudConfig config) async {
    if (_loadingState == LoadingState.loading) {
      return;
    }
    setStateSafely(() {
      configs = [];
      _loadingState = LoadingState.loading;
    });

    try {
      await jhRequest.requestDeleteConfig(
        id: config.id,
        parser: JHResponseParser.api2Success,
      );
    } on DioException catch (e) {
      log.error('requestDeleteConfig error: $e');
      snack('failed'.tr, e.errorMsg ?? '');
      setStateSafely(() => _loadingState = LoadingState.error);
      return;
    } catch (e) {
      log.error('requestDeleteConfig error: $e');
      snack('failed'.tr, e.toString());
      setStateSafely(() => _loadingState = LoadingState.error);
      return;
    }

    toast('success'.tr);
    _loadingState = LoadingState.success;

    _refresh();
  }

  Future<void> _uploadConfig(List<CloudConfigTypeEnum> types) async {
    if (_loadingState == LoadingState.loading) {
      return;
    }
    setStateSafely(() {
      configs = [];
      _loadingState = LoadingState.loading;
    });

    Map<CloudConfigTypeEnum, String> currentConfigMap = {};
    List<({int type, String version, String config})> uploadConfigs =
        currentConfigMap.entries
            .where((entry) => types.contains(entry.key))
            .map((entry) {
      return (
        type: entry.key.code,
        version: CloudConfigService.configTypeVersionMap[entry.key] ?? '1.0.0',
        config: entry.value,
      );
    }).toList();

    try {
      await jhRequest.requestBatchUploadConfig(
        configs: uploadConfigs,
        parser: JHResponseParser.api2Success,
      );
    } on DioException catch (e) {
      log.error('requestUploadConfig error: $e');
      snack('failed'.tr, e.errorMsg ?? '');
      setStateSafely(() => _loadingState = LoadingState.error);
      return;
    } catch (e) {
      log.error('requestUploadConfig error: $e');
      snack('failed'.tr, e.toString());
      setStateSafely(() => _loadingState = LoadingState.error);
      return;
    }

    toast('success'.tr);
    _loadingState = LoadingState.success;

    _refresh();
  }
}
