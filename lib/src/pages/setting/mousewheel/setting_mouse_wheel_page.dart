import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:jhentai/src/widget/native_uikit_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/config/ui_config.dart';
import 'package:jhentai/src/extension/widget_extension.dart';
import 'package:jhentai/src/setting/mouse_setting.dart';

import '../../../utils/text_input_formatter.dart';
import '../../../utils/toast_util.dart';

class SettingMouseWheelPage extends StatelessWidget {
  const SettingMouseWheelPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) => AdaptiveUIKitSettings(
        title: 'mouseWheelSetting'.tr,
        buildRows: (context) => NativeMenuRows()
          ..edit('wheelScrollSpeed', context, (_) => _buildSpeedEditor(),
              subtitle: mouseSetting.wheelScrollSpeed.value.toString()),
        fallback: _flutterSettings,
      );

  Widget _buildSpeedEditor() {
    var value = mouseSetting.wheelScrollSpeed.value.toString();
    return TextFormField(
      initialValue: value,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
          suffixIcon: IconButton(
              onPressed: () => _save(value), icon: const Icon(Icons.check))),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'\d|\.')),
        DoubleRangeTextInputFormatter(minValue: 0)
      ],
      onChanged: (text) => value = text,
      onFieldSubmitted: _save,
    );
  }

  void _save(String text) {
    final value = double.tryParse(text);
    if (value == null) return;
    mouseSetting.saveWheelScrollSpeed(value);
    toast('saveSuccess'.tr);
  }

  Widget _flutterSettings(BuildContext context) {
    return NativeWindowScaffold(
      scrollsUnderHeader: true,
      appBar: AppBar(centerTitle: true, title: Text('mouseWheelSetting'.tr)),
      body: Obx(() {
        TextEditingController wheelScrollSpeedController =
            TextEditingController(
                text: mouseSetting.wheelScrollSpeed.value.toString());

        return ListView(
          padding: const EdgeInsets.only(top: 16),
          children: [
            const NativeHeaderBoxInset(),
            ListTile(
              title: Text('wheelScrollSpeed'.tr),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 50,
                    child: TextField(
                      controller: wheelScrollSpeedController,
                      decoration: const InputDecoration(
                          isDense: true, labelStyle: TextStyle(fontSize: 12)),
                      textAlign: TextAlign.center,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'\d|\.')),
                        DoubleRangeTextInputFormatter(minValue: 0)
                      ],
                      onSubmitted: _save,
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.check,
                        color: UIConfig.resumePauseButtonColor(context)),
                    onPressed: () => _save(wheelScrollSpeedController.text),
                  ),
                ],
              ),
            ),
            const NativeSettingsFooter(),
          ],
        ).withListTileTheme(context);
      }),
    );
  }
}
