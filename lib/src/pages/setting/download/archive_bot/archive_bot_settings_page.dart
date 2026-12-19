import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:jhentai/src/widget/native_uikit_menu.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/extension/dio_exception_extension.dart';
import 'package:jhentai/src/extension/widget_extension.dart';
import 'package:jhentai/src/network/archive_bot_request.dart';
import 'package:jhentai/src/service/log.dart';
import 'package:jhentai/src/setting/archive_bot_setting.dart';
import 'package:jhentai/src/utils/snack_util.dart';
import 'package:jhentai/src/widget/eh_archive_bot_setting_dialog.dart';
import 'package:jhentai/src/widget/loading_state_indicator.dart';

import '../../../../model/archive_bot_response/archive_bot_response.dart';

class ArchiveBotSettingsPage extends StatefulWidget {
  const ArchiveBotSettingsPage({Key? key}) : super(key: key);

  @override
  State<ArchiveBotSettingsPage> createState() => _ArchiveBotSettingsPageState();
}

class _ArchiveBotSettingsPageState extends State<ArchiveBotSettingsPage> {
  LoadingState _balanceState = LoadingState.idle;
  LoadingState _checkinState = LoadingState.idle;

  final RxnInt _balance = RxnInt(null);

  @override
  void initState() {
    super.initState();

    if (archiveBotSetting.isReady) {
      _checkBalance();
    }
  }

  @override
  Widget build(BuildContext context) => AdaptiveUIKitSettings(
        title: 'archiveBotSettings'.tr,
        buildRows: (_) {
          final menu = NativeMenuRows()
            ..item('apiSetting',
                subtitle: archiveBotSetting.apiKey.value == null
                    ? 'apiKeyHint'.tr
                    : '••••••••',
                trailingIcon: Icons.keyboard_arrow_right,
                action: _showApiKeyDialog);
          if (archiveBotSetting.isReady) {
            final balance = _balance.value;
            menu.item('currentBalance',
                subtitle: balance == null ? null : '$balance GP',
                trailingIcon: _balanceState == LoadingState.error
                    ? Icons.error_outline
                    : Icons.refresh,
                action: _checkBalance);
            if (archiveBotSetting.botType.value.supportsCheckIn) {
              menu.item('dailyCheckin',
                  trailingIcon: switch (_checkinState) {
                    LoadingState.success => Icons.check,
                    LoadingState.error => Icons.error_outline,
                    LoadingState.loading => Icons.hourglass_empty,
                    _ => Icons.keyboard_arrow_right,
                  },
                  action: _checkin);
            }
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
        title: Text('archiveBotSettings'.tr),
        actions: const [],
      ),
      body: ListView(
        padding: const EdgeInsets.only(top: 16),
        children: [
          const NativeHeaderBoxInset(),
          _buildApiKeySetting(),
          if (archiveBotSetting.isReady) _buildBalance(),
          if (archiveBotSetting.isReady &&
              archiveBotSetting.botType.value.supportsCheckIn)
            _buildCheckin(),
          const NativeSettingsFooter(),
        ],
      ).withListTileTheme(context),
    );
  }

  Widget _buildApiKeySetting() {
    return ListTile(
      title: Text('apiSetting'.tr),
      subtitle: Text(archiveBotSetting.apiKey.value == null
          ? 'apiKeyHint'.tr
          : archiveBotSetting.apiKey.value.toString()),
      trailing: const Icon(Icons.keyboard_arrow_right),
      onTap: _showApiKeyDialog,
    );
  }

  Widget _buildBalance() {
    return ListTile(
      title: Text('currentBalance'.tr),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          LoadingStateIndicator(
            loadingState: _balanceState,
            useCupertinoIndicator: true,
            successWidgetBuilder: () =>
                Text(_balance.value == null ? '' : '${_balance.value} GP'),
            errorWidgetBuilder: () => const Icon(Icons.error_outline),
          ),
        ],
      ),
      onTap: _checkBalance,
    );
  }

  Widget _buildCheckin() {
    return ListTile(
      title: Text('dailyCheckin'.tr),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          LoadingStateIndicator(
            loadingState: _checkinState,
            useCupertinoIndicator: true,
            idleWidgetBuilder: () => const Icon(Icons.keyboard_arrow_right),
            successWidgetBuilder: () => const Icon(Icons.check_circle_outline),
            errorWidgetBuilder: () => const Icon(Icons.error_outline),
          ),
        ],
      ),
      onTap: _checkin,
    );
  }

  Future<void> _showApiKeyDialog() async {
    bool? result = await showDialog(
      context: context,
      builder: (_) => EHArchiveBotSettingDialog(
        botType: archiveBotSetting.botType.value,
        apiAddress: archiveBotSetting.apiAddress.value,
        apiKey: archiveBotSetting.apiKey.value,
      ),
    );

    if (result == true) {
      setStateSafely(() {
        _checkBalance();
      });
    }
  }

  Future<void> _checkBalance() async {
    if (_balanceState == LoadingState.loading) {
      return;
    }
    if (!archiveBotSetting.isReady) {
      return;
    }

    setStateSafely(() => _balanceState = LoadingState.loading);

    try {
      ArchiveBotResponse response = await archiveBotRequest.requestBalance(
        botType: archiveBotSetting.botType.value,
        apiAddress: archiveBotSetting.apiAddress.value!,
        apiKey: archiveBotSetting.apiKey.value!,
      );
      log.info('Check balance response: $response');

      if (response.isSuccess) {
        setStateSafely(() {
          _balanceState = LoadingState.success;
          _balance.value =
              archiveBotSetting.botType.value.parseBalance(response.data).gp;
        });
      } else {
        snack('checkBalanceFailed'.tr, response.errorMessage);
        setStateSafely(() => _balanceState = LoadingState.error);
      }
    } on DioException catch (e) {
      log.error('Failed to check balance', e.errorMsg, e.stackTrace);
      snack('checkBalanceFailed'.tr, e.errorMsg ?? '');
      setStateSafely(() => _balanceState = LoadingState.error);
    } catch (e) {
      log.error('Failed to check balance', e.toString(), StackTrace.current);
      snack('checkBalanceFailed'.tr, e.toString());
      setStateSafely(() => _balanceState = LoadingState.error);
    }
  }

  Future<void> _checkin() async {
    if (_checkinState == LoadingState.loading) {
      return;
    }
    if (!archiveBotSetting.isReady) {
      return;
    }
    if (!archiveBotSetting.botType.value.supportsCheckIn) {
      return;
    }

    setStateSafely(() => _checkinState = LoadingState.loading);

    try {
      ArchiveBotResponse response = await archiveBotRequest.requestCheckIn(
        botType: archiveBotSetting.botType.value,
        apiAddress: archiveBotSetting.apiAddress.value!,
        apiKey: archiveBotSetting.apiKey.value!,
      );
      log.info('Checkin response: $response');
      if (response.isSuccess) {
        final checkInVO =
            archiveBotSetting.botType.value.parseCheckIn(response.data);
        setStateSafely(() {
          _checkinState = LoadingState.success;
          _balance.value = checkInVO.currentGP;
        });
        snack(
            'checkInSuccess'.tr,
            'checkInSuccessHint'.trArgs(
                [checkInVO.getGP.toString(), checkInVO.currentGP.toString()]));
      } else {
        snack('checkInFailed'.tr, response.errorMessage);
        setStateSafely(() => _checkinState = LoadingState.error);
      }
    } on DioException catch (e) {
      log.error('Failed to checkin', e.errorMsg, e.stackTrace);
      snack('checkInFailed'.tr, e.errorMsg ?? '');
      setStateSafely(() => _checkinState = LoadingState.error);
    } catch (e) {
      log.error('Failed to checkin', e.toString(), StackTrace.current);
      snack('checkInFailed'.tr, e.toString());
      setStateSafely(() => _checkinState = LoadingState.error);
    }
  }
}
