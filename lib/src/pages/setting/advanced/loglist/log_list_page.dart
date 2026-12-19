import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:jhentai/src/widget/native_uikit_menu.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/extension/widget_extension.dart';
import 'package:jhentai/src/service/log.dart';
import 'package:jhentai/src/widget/eh_wheel_speed_controller.dart';
import 'package:path/path.dart';

import '../../../../routes/routes.dart';
import '../../../../utils/route_util.dart';

class LogListPage extends StatefulWidget {
  const LogListPage({Key? key}) : super(key: key);

  @override
  _LogListPageState createState() => _LogListPageState();
}

class _LogListPageState extends State<LogListPage> {
  List<File> logs = [];

  ScrollController scrollController = ScrollController();

  @override
  void initState() {
    super.initState();

    if (log.logDirPath != null) {
      Directory logDir = Directory(log.logDirPath!);
      if (logDir.existsSync()) {
        logs = logDir.listSync().whereType<File>().toList();
        logs.sort((a, b) => b.path.compareTo(a.path));
      }
    }
  }

  @override
  void dispose() {
    super.dispose();
    scrollController.dispose();
  }

  @override
  Widget build(BuildContext context) => AdaptiveUIKitSettings(
        title: 'logList'.tr,
        buildRows: (_) {
          final menu = NativeMenuRows();
          for (final log in logs) {
            menu.item(log.path, title: basename(log.path), action: () => toRoute(Routes.log, arguments: log));
          }
          return menu;
        },
        fallback: _flutterList,
      );

  Widget _flutterList(BuildContext context) {
    return NativeWindowScaffold(
      scrollsUnderHeader: true,
      appBar: AppBar(centerTitle: true, title: Text('logList'.tr)),
      body: EHWheelSpeedController(
        controller: scrollController,
        child: Builder(
            builder: (context) => ListView(
                  controller: scrollController,
                  padding: NativeHeaderInset.paddingOf(context),
                  children: [
                    for (final log in logs)
                      ListTile(title: Text(basename(log.path)), onTap: () => toRoute(Routes.log, arguments: log)),
                    const NativeSettingsFooter(),
                  ],
                ).withListTileTheme(context).enableMouseDrag(withScrollBar: true)),
      ),
    );
  }
}
