import 'package:jhentai/src/widget/native_window_scaffold.dart';
import 'package:jhentai/src/widget/native_uikit_menu.dart';
import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/consts/eh_consts.dart';
import 'package:jhentai/src/extension/dio_exception_extension.dart';
import 'package:jhentai/src/extension/widget_extension.dart';
import 'package:jhentai/src/network/eh_request.dart';
import 'package:jhentai/src/routes/routes.dart';
import 'package:jhentai/src/setting/site_setting.dart';
import 'package:jhentai/src/setting/user_setting.dart';
import 'package:jhentai/src/utils/cookie_util.dart';
import 'package:jhentai/src/utils/eh_spider_parser.dart';
import 'package:jhentai/src/widget/loading_state_indicator.dart';
import 'package:retry/retry.dart';
import 'package:url_launcher/url_launcher_string.dart';

import 'dart:io';
import '../../../exception/eh_site_exception.dart';
import '../../../setting/eh_setting.dart';
import '../../../service/log.dart';
import '../../../utils/route_util.dart';
import '../../../utils/snack_util.dart';

import '../../../model/profile.dart';

class SettingEHPage extends StatefulWidget {
  const SettingEHPage({Key? key}) : super(key: key);

  @override
  State<SettingEHPage> createState() => _SettingEHPageState();
}

class _SettingEHPageState extends State<SettingEHPage> {
  bool isDonator = false;
  int? currentConsumption;
  int? totalLimit;
  int? resetCost;

  LoadingState imageLimitLoadingState = LoadingState.idle;
  LoadingState resetLimitLoadingState = LoadingState.idle;

  String credit = '';
  String gp = '';
  String hath = '';
  LoadingState assetsLoadingState = LoadingState.idle;

  List<Profile> profiles = [];
  LoadingState profileLoadingState = LoadingState.idle;

  @override
  void initState() {
    super.initState();
    fetchDataFromHomePage();
    _loadProfile();
    getAssets();
  }

  @override
  Widget build(BuildContext context) {
    if (!userSetting.hasLoggedIn()) {
      return const SizedBox();
    }
    return AdaptiveUIKitSettings(
        title: 'ehSetting'.tr,
        buildRows: _nativeRows,
        fallback: _flutterSettings);
  }

  NativeMenuRows _nativeRows(BuildContext context) {
    final menu = NativeMenuRows()
      ..choose<String>(
          'site',
          ehSetting.site.value,
          const [('EH', 'E-Hentai', true), ('EX', 'EXHentai', true)],
          _selectSite);
    if (ehSetting.site.value == 'EX') {
      menu.toggle(
          'redirect2Eh', ehSetting.redirect2Eh.value, ehSetting.saveRedirect2Eh,
          subtitle: 'redirect2EhHint'.tr);
    }
    final selected = profiles.where((profile) => profile.selected).firstOrNull;
    if (profileLoadingState == LoadingState.success && selected != null) {
      menu.choose<int>(
          'profileSetting',
          selected.number,
          [
            for (final profile in profiles) (profile.number, profile.name, true)
          ],
          _selectProfile,
          subtitle: 'resetIfSwitchSite'.tr);
    } else {
      menu.item('profileSetting',
          subtitle: 'resetIfSwitchSite'.tr,
          trailingIcon: Icons.refresh,
          action: _loadProfile);
    }
    return menu
      ..item('siteSetting',
          subtitle: 'siteSettingHint'.tr,
          trailingIcon: Icons.keyboard_arrow_right,
          action: _openSiteSettings)
      ..item('imageLimits',
          subtitle: imageLimitLoadingState != LoadingState.success
              ? null
              : isDonator
                  ? '$currentConsumption / $totalLimit · ${'resetCost'.tr} $resetCost GP'
                  : 'isNotDonator'.tr,
          trailingIcon: Icons.refresh,
          action: fetchDataFromHomePage,
          destructiveAction: resetLimit)
      ..item('assets',
          subtitle: assetsLoadingState == LoadingState.success
              ? 'GP: $gp    Credits: $credit    Hath: $hath'
              : null,
          trailingIcon: Icons.refresh,
          action: getAssets)
      ..item('myTags',
          subtitle: 'myTagsHint'.tr,
          trailingIcon: Icons.keyboard_arrow_right,
          action: () => toRoute(Routes.tagSets));
  }

  Widget _flutterSettings(BuildContext context) {
    return NativeWindowScaffold(
      scrollsUnderHeader: true,
      appBar: AppBar(centerTitle: true, title: Text('ehSetting'.tr)),
      body: Obx(
        () => ListView(
          padding: const EdgeInsets.only(top: 16),
          children: [
            const NativeHeaderBoxInset(),
            _buildSiteSegmentControl(),
            _buildRedirect2EH(),
            _buildProfile(),
            _buildSiteSetting(),
            _buildImageLimit(),
            _buildAssets(),
            _buildMyTags(),
            const NativeSettingsFooter(),
          ],
        ).withListTileTheme(context),
      ),
    );
  }

  Widget _buildSiteSegmentControl() {
    return ListTile(
      title: Text('site'.tr),
      onTap: () =>
          ehSetting.saveSite(ehSetting.site.value == 'EH' ? 'EX' : 'EH'),
      trailing: CupertinoSlidingSegmentedControl<String>(
        groupValue: ehSetting.site.value,
        children: const {
          'EH': Text('E-Hentai'),
          'EX': Text('EXHentai'),
        },
        onValueChanged: (value) => _selectSite(value ?? 'EH'),
      ),
    );
  }

  Widget _buildRedirect2EH() {
    if (ehSetting.site.value == 'EH') {
      return const SizedBox();
    }

    return SwitchListTile(
      title: Text('redirect2Eh'.tr),
      subtitle: Text('redirect2EhHint'.tr),
      value: ehSetting.redirect2Eh.value,
      onChanged: ehSetting.saveRedirect2Eh,
    ).fadeIn();
  }

  Widget _buildProfile() {
    return ListTile(
      title: Text('profileSetting'.tr),
      subtitle: Text('resetIfSwitchSite'.tr),
      onTap: _loadProfile,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          LoadingStateIndicator(
            useCupertinoIndicator: true,
            loadingState: profileLoadingState,
            indicatorRadius: 10,
            idleWidgetBuilder: () => const SizedBox(),
            errorWidgetSameWithIdle: true,
            successWidgetBuilder: () {
              int number = profiles.firstWhere((p) => p.selected).number;
              return DropdownButton<int>(
                value: number,
                elevation: 4,
                alignment: AlignmentDirectional.centerEnd,
                onChanged: (int? newValue) => _selectProfile(newValue ?? 1),
                items: profiles
                    .map((p) =>
                        DropdownMenuItem(child: Text(p.name), value: p.number))
                    .toList(),
              );
            },
          ).marginOnly(right: 4),
          const Icon(Icons.keyboard_arrow_right),
        ],
      ),
    );
  }

  Widget _buildSiteSetting() {
    return ListTile(
      title: Text('siteSetting'.tr),
      subtitle: Text('siteSettingHint'.tr),
      trailing: const Icon(Icons.keyboard_arrow_right),
      onTap: _openSiteSettings,
    );
  }

  void _selectSite(String value) {
    ehSetting.saveSite(value);
    _loadProfile();
  }

  void _selectProfile(int number) {
    ehRequest.storeEHCookies([Cookie('sp', number.toString())]);
    setStateSafely(() {
      for (final profile in profiles) {
        profile.selected = profile.number == number;
      }
    });
  }

  Future<void> _openSiteSettings() async {
    if (GetPlatform.isDesktop) {
      launchUrlString(EHConsts.EUconfig);
      return;
    }
    await toRoute(Routes.webview, arguments: {
      'title': 'siteSetting'.tr,
      'url': EHConsts.EUconfig,
      'cookies': CookieUtil.parse2String(ehRequest.cookies),
    });
    siteSetting.fetchDataFromEH();
  }

  Widget _buildImageLimit() {
    return GestureDetector(
      onLongPress: resetLimit,
      child: ListTile(
        title: Text('imageLimits'.tr),
        subtitle: LoadingStateIndicator(
          loadingState: imageLimitLoadingState,
          loadingWidgetBuilder: () => const Text(''),
          idleWidgetBuilder: () => const Text(''),
          errorWidgetSameWithIdle: true,
          successWidgetBuilder: () => isDonator
              ? Text('${'resetCost'.tr} $resetCost GP').fadeIn()
              : Text('isNotDonator'.tr),
        ),
        onTap: fetchDataFromHomePage,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            LoadingStateIndicator(
              useCupertinoIndicator: true,
              loadingState: imageLimitLoadingState,
              indicatorRadius: 10,
              idleWidgetBuilder: () => const SizedBox(),
              errorWidgetSameWithIdle: true,
              successWidgetBuilder: () => isDonator
                  ? Text('$currentConsumption / $totalLimit').fadeIn()
                  : const Text(''),
            ).marginOnly(right: 4),
            const Icon(Icons.keyboard_arrow_right),
          ],
        ),
      ),
    );
  }

  Widget _buildAssets() {
    return ListTile(
      title: Text('assets'.tr),
      subtitle: LoadingStateIndicator(
        loadingState: assetsLoadingState,
        loadingWidgetBuilder: () => const Text(''),
        idleWidgetBuilder: () => const Text(''),
        errorWidgetSameWithIdle: true,
        successWidgetBuilder: () =>
            Text('GP: $gp    Credits: $credit    Hath: $hath').fadeIn(),
      ),
      onTap: getAssets,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          LoadingStateIndicator(
            useCupertinoIndicator: true,
            loadingState: assetsLoadingState,
            indicatorRadius: 10,
            idleWidgetBuilder: () => const SizedBox(),
            errorWidgetSameWithIdle: true,
          ).marginOnly(right: 4),
          const Icon(Icons.keyboard_arrow_right),
        ],
      ),
    );
  }

  Widget _buildMyTags() {
    return ListTile(
      title: Text('myTags'.tr),
      subtitle: Text('myTagsHint'.tr),
      trailing: const Icon(Icons.keyboard_arrow_right),
      onTap: () => toRoute(Routes.tagSets),
    );
  }

  Future<void> fetchDataFromHomePage() async {
    if (imageLimitLoadingState == LoadingState.loading) {
      return;
    }
    if (!userSetting.hasLoggedIn()) {
      return;
    }

    log.debug('Fetch image quota');

    setStateSafely(() {
      imageLimitLoadingState = LoadingState.loading;
    });

    ({
      bool isDonator,
      int? currentConsumption,
      int? totalLimit,
      int? resetCost
    }) result;
    try {
      result = await retry(
        () async {
          return ehRequest.requestHomePage(
              parser: EHSpiderParser.homePage2ImageLimit);
        },
        retryIf: (e) => e is DioException,
        maxAttempts: 3,
      );
    } on DioException catch (e) {
      log.error('Fetch image quota failed', e.errorMsg);
      snack('fetchImageQuotaFailed'.tr, e.errorMsg ?? '', isShort: false);
      setStateSafely(() {
        imageLimitLoadingState = LoadingState.error;
      });
      return;
    } on EHSiteException catch (e) {
      log.error('Fetch image quota failed', e.message);
      snack('fetchImageQuotaFailed'.tr, e.message, isShort: false);
      setStateSafely(() {
        imageLimitLoadingState = LoadingState.error;
      });
      return;
    } catch (e) {
      log.error('Fetch image quota failed', e);
      snack('fetchImageQuotaFailed'.tr, e.toString(), isShort: false);
      setStateSafely(() {
        imageLimitLoadingState = LoadingState.error;
      });
      return;
    }

    log.debug('Fetch image quota success');

    setStateSafely(() {
      isDonator = result.isDonator;
      currentConsumption = result.currentConsumption;
      totalLimit = result.totalLimit;
      resetCost = result.resetCost;
      imageLimitLoadingState = LoadingState.success;
    });
  }

  Future<void> getAssets() async {
    if (assetsLoadingState == LoadingState.loading) {
      return;
    }

    setStateSafely(() {
      assetsLoadingState = LoadingState.loading;
    });

    log.debug('Get eh assets from exchange page');

    // Start both requests concurrently
    Future<Map<String, String>> gpCreditFuture = ehRequest.requestExchangePage(
        parser: EHSpiderParser.exchangePage2Assets);
    Future<String?> hathFuture =
        ehRequest.requestHathPage(parser: EHSpiderParser.hathPage2Hath);

    Map<String, String>? assets;
    try {
      assets = await gpCreditFuture;
    } on DioException catch (e) {
      log.error('Get eh assets failed', e.errorMsg);
    } on EHSiteException catch (e) {
      log.error('Get eh assets failed', e.message);
    } catch (e) {
      log.error('Get eh assets failed', e);
    }

    setStateSafely(() {
      gp = assets?['gp'] ?? '-1';
      credit = assets?['credit'] ?? '-1';
    });

    String? h;
    try {
      h = await hathFuture;
    } on DioException catch (e) {
      log.error('Get hath failed', e.errorMsg);
    } on EHSiteException catch (e) {
      log.error('Get hath failed', e.message);
    } catch (e) {
      log.error('Get hath failed', e);
    }

    setStateSafely(() {
      hath = h ?? '-1';
    });

    setStateSafely(() {
      assetsLoadingState = LoadingState.success;
    });
  }

  Future<void> _loadProfile() async {
    if (profileLoadingState == LoadingState.loading) {
      return;
    }

    setStateSafely(() {
      profileLoadingState = LoadingState.loading;
    });

    log.debug('Load profile');

    try {
      var settings = await retry(
        () => ehRequest
            .requestSettingPage(EHSpiderParser.settingPage2SiteSetting),
        retryIf: (e) => e is DioException,
        maxAttempts: 3,
      );
      profiles = settings.profiles;
    } on DioException catch (e) {
      log.error('Load profile fail', e.errorMsg);
      snack('loadProfileFailed'.tr, e.errorMsg ?? '', isShort: false);
      setStateSafely(() {
        profileLoadingState = LoadingState.error;
      });
      return;
    } on EHSiteException catch (e) {
      log.error('Load profile fail', e.message);
      snack('loadProfileFailed'.tr, e.message, isShort: false);
      setStateSafely(() {
        profileLoadingState = LoadingState.error;
      });
      return;
    } catch (e) {
      log.error('Load profile fail', e.toString());
      setStateSafely(() {
        profileLoadingState = LoadingState.error;
      });
      return;
    }

    setStateSafely(() {
      profileLoadingState = LoadingState.success;
    });
  }

  Future<void> resetLimit() async {
    if (resetLimitLoadingState == LoadingState.loading) {
      return;
    }

    setStateSafely(() {
      resetLimitLoadingState = LoadingState.loading;
    });

    try {
      await ehRequest.requestResetImageLimit();
    } on DioException catch (e) {
      log.error('Reset image quota failed', e.errorMsg);
      snack('Reset image quota failed'.tr, e.errorMsg ?? '', isShort: false);
      setStateSafely(() {
        resetLimitLoadingState = LoadingState.error;
      });
      return;
    } on EHSiteException catch (e) {
      log.error('Reset image quota failed', e.message);
      snack('Reset image quota failed'.tr, e.message, isShort: false);
      setStateSafely(() {
        resetLimitLoadingState = LoadingState.error;
      });
      return;
    }

    setStateSafely(() {
      resetLimitLoadingState = LoadingState.success;
    });

    fetchDataFromHomePage();
    getAssets();
  }
}
