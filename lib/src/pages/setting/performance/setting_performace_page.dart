import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:jhentai/src/widget/native_uikit_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/extension/widget_extension.dart';

import '../../../config/ui_config.dart';
import '../../../setting/performance_setting.dart';
import '../../../utils/text_input_formatter.dart';
import '../../../utils/toast_util.dart';

class SettingPerformancePage extends StatefulWidget {
  const SettingPerformancePage({super.key});

  @override
  State<SettingPerformancePage> createState() => _SettingPerformancePageState();
}

class _SettingPerformancePageState extends State<SettingPerformancePage> {
  final TextEditingController maxGalleryNum4AnimationController =
      TextEditingController(
          text: performanceSetting.maxGalleryNum4Animation.value.toString());

  @override
  void dispose() {
    maxGalleryNum4AnimationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AdaptiveUIKitSettings(
        title: 'performanceSetting'.tr,
        buildRows: (context) => NativeMenuRows()
          ..edit(
              'maxGalleryNum4Animation', context, _buildMaxGalleryNum4Animation,
              subtitle:
                  '${performanceSetting.maxGalleryNum4Animation.value} · ${'maxGalleryNum4AnimationHint'.tr}'),
        fallback: _flutterSettings,
      );

  Widget _flutterSettings(BuildContext context) {
    return NativeWindowScaffold(
      scrollsUnderHeader: true,
      appBar: AppBar(centerTitle: true, title: Text('performanceSetting'.tr)),
      body: ListView(
        padding: const EdgeInsets.only(top: 16),
        children: [
          const NativeHeaderBoxInset(),
          _buildMaxGalleryNum4Animation(context),
          const NativeSettingsFooter(),
        ],
      ).withListTileTheme(context),
    );
  }

  Widget _buildMaxGalleryNum4Animation(BuildContext context) {
    return ListTile(
      title: Text('maxGalleryNum4Animation'.tr),
      subtitle: Text('maxGalleryNum4AnimationHint'.tr),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 50,
            child: TextField(
              controller: maxGalleryNum4AnimationController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                  isDense: true, labelStyle: TextStyle(fontSize: 12)),
              textAlign: TextAlign.center,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                IntRangeTextInputFormatter(minValue: 0),
              ],
            ),
          ),
          IconButton(
            onPressed: () {
              int? value =
                  int.tryParse(maxGalleryNum4AnimationController.value.text);
              if (value == null) {
                return;
              }
              performanceSetting.setMaxGalleryNum4Animation(value);
              toast('saveSuccess'.tr);
            },
            icon: Icon(Icons.check,
                color: UIConfig.resumePauseButtonColor(context)),
          ),
        ],
      ),
    );
  }
}
