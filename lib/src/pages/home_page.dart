import 'dart:async';

import 'package:args/args.dart';
import 'package:clipboard/clipboard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/config/ui_config.dart';
import 'package:jhentai/src/model/gallery_image_page_url.dart';
import 'package:jhentai/src/model/gallery_url.dart';
import 'package:jhentai/src/pages/details/details_page_logic.dart';
import 'package:jhentai/src/pages/gallery_image/gallery_image_page_logic.dart';
import 'package:jhentai/src/pages/layout/desktop/desktop_layout_page.dart';
import 'package:jhentai/src/pages/layout/mobile_v2/mobile_layout_page_v2.dart';
import 'package:jhentai/src/pages/layout/mobile_v2/mobile_layout_page_v2_logic.dart';
import 'package:jhentai/src/pages/layout/tablet_v2/tablet_layout_page_v2.dart';
import 'package:jhentai/src/setting/style_setting.dart';
import 'package:jhentai/src/setting/user_setting.dart';
import 'package:jhentai/src/service/log.dart';
import 'package:jhentai/src/service/native_browse_service.dart';
import 'package:jhentai/src/utils/toast_util.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:window_manager/window_manager.dart';

import '../mixin/window_widget_mixin.dart';
import '../mixin/login_required_logic_mixin.dart';
import '../model/jh_layout.dart';
import '../routes/routes.dart';
import '../setting/advanced_setting.dart';
import '../setting/preference_setting.dart';
import '../utils/adaptive_pane_navigation.dart';
import '../utils/route_util.dart';
import '../utils/snack_util.dart';

const int left = 1;
const int right = 2;
const int fullScreen = 3;
const int leftV2 = 4;
const int rightV2 = 5;

Routing leftRouting = Routing();
Routing rightRouting = Routing();

/// Command line arguments passed to the app when launched from outside, e.g.
/// `JHenTai.exe -g "https://e-hentai.org/g/1234567/abcdef1234/"`.
///
/// Assigned in main() before runApp, consumed in [_HomePageState._initLaunchArguments],
/// only meaningful on desktop platforms.
List<String> launchArguments = [];

/// Core widget to decide which layout to be applied
class HomePage extends StatefulWidget {
  const HomePage({Key? key}) : super(key: key);

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with LoginRequiredMixin, WindowListener, WindowWidgetMixin {
  StreamSubscription? _intentDataStreamSubscription;
  String? _lastDetectedText;
  bool? _usesNativeBrowse = GetPlatform.isIOS && styleSetting.dashboardLiquidGlass.value ? null : false;
  bool _changingBrowse = false;
  Worker? _browsePreference;
  Worker? _browseNavigationPreferences;
  Worker? _browsePalettePreferences;

  late final AppLifecycleListener _listener;

  @override
  void initState() {
    super.initState();
    initToast(context);
    _initSharingIntent();
    _handleUrlInClipBoard();
    _initLaunchArguments();

    _listener = AppLifecycleListener(onResume: _handleUrlInClipBoard);
    if (GetPlatform.isIOS) {
      _browsePreference = ever(styleSetting.dashboardLiquidGlass, (_) => unawaited(_updateBrowse()));
      _browseNavigationPreferences = everAll([
        preferenceSetting.hideBottomBar,
        preferenceSetting.enableSwipeBackGesture,
        preferenceSetting.enableQuickSearchDrawerGesture,
        preferenceSetting.drawerGestureEdgeWidth,
        preferenceSetting.hideScroll2TopButton,
        preferenceSetting.simpleDashboardMode,
      ], (_) => unawaited(NativeBrowseService.updateNavigationSettings()));
      _browsePalettePreferences = everAll([
        styleSetting.themeMode,
        styleSetting.lightThemeColor,
        styleSetting.darkThemeColor,
        styleSetting.pureBlackBackground,
      ], (_) => _schedulePaletteSync());
      adaptivePaneNavigation.addListener(_resumeBrowseChange);
      MobileLayoutPageV2Logic.sectionChanges.addListener(_resumeBrowseChange);
      if (_usesNativeBrowse == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_updateBrowse()));
      }
    }
  }

  void _schedulePaletteSync() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(NativeBrowseService.updatePalette(context));
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (GetPlatform.isIOS && NativeBrowseService.isActive) {
      _schedulePaletteSync();
    }
  }

  void _resumeBrowseChange() {
    if (_usesNativeBrowse == false && styleSetting.dashboardLiquidGlass.value) unawaited(_updateBrowse());
  }

  bool get _legacySettingsOpen {
    if (_usesNativeBrowse != false) return false;
    final route = adaptivePaneNavigation.topPageRoute(AdaptivePane.left)?.settings.name;
    if (route?.startsWith(Routes.setting) == true) return true;
    return Get.isRegistered<MobileLayoutPageV2Logic>() && Get.find<MobileLayoutPageV2Logic>().state.selectedNavigationIndex == 2;
  }

  Future<void> _updateBrowse() async {
    if (!mounted || _changingBrowse) return;
    _changingBrowse = true;
    try {
      bool requested;
      do {
        requested = styleSetting.dashboardLiquidGlass.value;
        if (requested && _legacySettingsOpen) return;
        if (!requested && _usesNativeBrowse != false) {
          // Render the Flutter home before releasing the UIKit cover.
          setState(() => _usesNativeBrowse = false);
          await WidgetsBinding.instance.endOfFrame;
        }
        if (!mounted) return;
        final started = requested ? await NativeBrowseService.start(context) : await NativeBrowseService.stop();
        if (!mounted) return;
        if (started) styleSetting.actualLayout = LayoutMode.mobileV2;
        if (_usesNativeBrowse != started) setState(() => _usesNativeBrowse = started);
      } while (requested != styleSetting.dashboardLiquidGlass.value);
    } finally {
      _changingBrowse = false;
    }
  }

  @override
  void dispose() {
    _browsePreference?.dispose();
    _browseNavigationPreferences?.dispose();
    _browsePalettePreferences?.dispose();
    adaptivePaneNavigation.removeListener(_resumeBrowseChange);
    MobileLayoutPageV2Logic.sectionChanges.removeListener(_resumeBrowseChange);
    super.dispose();
    _intentDataStreamSubscription?.cancel();
    _listener.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_usesNativeBrowse != false) {
      return ColoredBox(
        color: UIConfig.backGroundColor(context),
        child: const Stack(
          fit: StackFit.expand,
          children: [
            SizedBox.expand(),
            NativeBrowseSettingsHost(),
          ],
        ),
      );
    }
    return buildWindow(
      child: LayoutBuilder(
        builder: (_, constraints) => Obx(
          () {
            final preferred = styleSetting.layout.value;
            final resolved = resolveLayoutMode(preferred, constraints.maxWidth, isDesktop: GetPlatform.isDesktop);
            styleSetting.actualLayout = resolved;

            // Keep the same navigation shell mounted across compact/wide sizes.
            if (preferred == LayoutMode.tabletV2 || preferred == LayoutMode.tablet || (preferred == LayoutMode.automatic && !GetPlatform.isDesktop)) {
              return TabletLayoutPageV2(compact: resolved == LayoutMode.mobileV2);
            }
            if (resolved == LayoutMode.mobileV2) {
              return MobileLayoutPageV2();
            }

            styleSetting.actualLayout = LayoutMode.desktop;
            return DesktopLayoutPage();
          },
        ),
      ),
    );
  }

  /// Listen to share or open urls/text coming from outside the app while the app is in the memory or is closed
  void _initSharingIntent() {
    if (!GetPlatform.isAndroid) {
      return;
    }

    ReceiveSharingIntent.instance.getInitialMedia().then(
      (List<SharedMediaFile> files) {
        if (files.isEmpty) {
          return;
        }

        SharedMediaFile file = files.first;
        if (file.type != SharedMediaType.url && file.type != SharedMediaType.text) {
          return;
        }

        GalleryUrl? galleryUrl = GalleryUrl.tryParse(file.path);
        if (galleryUrl != null) {
          toRoute(
            Routes.details,
            arguments: DetailsPageArgument(galleryUrl: galleryUrl),
            offAllBefore: false,
            preventDuplicates: false,
          );
          return;
        }

        GalleryImagePageUrl? galleryImagePageUrl = GalleryImagePageUrl.tryParse(file.path);
        if (galleryImagePageUrl != null) {
          toRoute(
            Routes.imagePage,
            arguments: GalleryImagePageArgument(galleryImagePageUrl: galleryImagePageUrl),
            offAllBefore: false,
          );
          return;
        }

        toast('Invalid jump link', isShort: false);
      },
    ).whenComplete(() {
      ReceiveSharingIntent.instance.reset();
    });

    _intentDataStreamSubscription = ReceiveSharingIntent.instance.getMediaStream().listen(
      (List<SharedMediaFile> files) {
        if (files.isEmpty) {
          return;
        }

        SharedMediaFile file = files.first;
        if (file.type != SharedMediaType.url && file.type != SharedMediaType.text) {
          return;
        }

        GalleryUrl? galleryUrl = GalleryUrl.tryParse(file.path);
        if (galleryUrl != null) {
          untilRoute(currentRoute: Routes.details, predicate: (route) => route.settings.name != Routes.read);
          toRoute(
            Routes.details,
            arguments: DetailsPageArgument(galleryUrl: galleryUrl),
            offAllBefore: false,
            preventDuplicates: false,
          );
          return;
        }

        GalleryImagePageUrl? galleryImagePageUrl = GalleryImagePageUrl.tryParse(file.path);
        if (galleryImagePageUrl != null) {
          untilRoute(currentRoute: Routes.details, predicate: (route) => route.settings.name != Routes.read);
          toRoute(
            Routes.imagePage,
            arguments: GalleryImagePageArgument(galleryImagePageUrl: galleryImagePageUrl),
            offAllBefore: false,
          );
          return;
        }
      },
      onError: (e) {
        log.error('ReceiveSharingIntent Error!', e);
        log.uploadError(e);
      },
    );
  }

  /// Handle command line arguments passed to the app on launch, e.g.
  /// `JHenTai.exe -g "https://e-hentai.org/g/1234567/abcdef1234/"`, so that
  /// external software can open a gallery directly (desktop only).
  void _initLaunchArguments() {
    if (!GetPlatform.isDesktop || launchArguments.isEmpty) {
      return;
    }

    log.info('Launch arguments: $launchArguments');

    /// Defer to after the first frame so that the navigator is ready.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      String? url = _parseGalleryUrlArgument();
      if (url == null) {
        return;
      }

      GalleryUrl? galleryUrl = GalleryUrl.tryParse(url);
      if (galleryUrl != null) {
        if (!galleryUrl.isEH && !userSetting.hasLoggedIn()) {
          showLoginToast();
          return;
        }
        toRoute(
          Routes.details,
          arguments: DetailsPageArgument(galleryUrl: galleryUrl),
          offAllBefore: false,
          preventDuplicates: false,
        );
        return;
      }

      GalleryImagePageUrl? galleryImagePageUrl = GalleryImagePageUrl.tryParse(url);
      if (galleryImagePageUrl != null) {
        toRoute(
          Routes.imagePage,
          arguments: GalleryImagePageArgument(galleryImagePageUrl: galleryImagePageUrl),
          offAllBefore: false,
        );
        return;
      }

      toast('Invalid jump link', isShort: false);
    });
  }

  /// Extract the url following `-g`/`--gallery` from launch arguments. Returns
  /// null when the argument is absent or malformed.
  String? _parseGalleryUrlArgument() {
    ArgParser parser = ArgParser()..addOption('gallery', abbr: 'g');
    String? url;
    try {
      url = parser.parse(launchArguments)['gallery'];
    } on ArgParserException catch (e) {
      /// Flutter injects engine flags (e.g. `--enable-dart-profiling`) into the
      /// argument list in debug mode, which ArgParser rejects. Tolerate unknown
      /// options by falling back to a manual scan.
      log.warning('Failed to parse launch arguments, fallback to manual scan', e);
      for (int i = 0; i < launchArguments.length; i++) {
        String arg = launchArguments[i];
        if ((arg == '-g' || arg == '--gallery') && i + 1 < launchArguments.length) {
          url = launchArguments[i + 1];
          break;
        }
        if (arg.startsWith('--gallery=')) {
          url = arg.substring('--gallery='.length);
          break;
        }
      }
    }

    if (url == null || url.trim().isEmpty) {
      return null;
    }
    return url.trim();
  }

  /// a gallery url exists in clipboard, show dialog to check whether enter detail page
  void _handleUrlInClipBoard() async {
    if (advancedSetting.enableCheckClipboard.isFalse) {
      return;
    }

    String rawText = await FlutterClipboard.paste();
    GalleryUrl? galleryUrl = GalleryUrl.tryParse(rawText);
    GalleryImagePageUrl? galleryImagePageUrl = GalleryImagePageUrl.tryParse(rawText);

    if (galleryUrl == null && galleryImagePageUrl == null) {
      return;
    }

    /// show snack only once
    if (rawText == _lastDetectedText) {
      return;
    }

    _lastDetectedText = rawText;
    if (galleryUrl != null) {
      snack(
        'galleryUrlDetected'.tr,
        '${'galleryUrlDetectedHint'.tr}: ${galleryUrl.url}',
        onPressed: () {
          if (!galleryUrl.isEH && !userSetting.hasLoggedIn()) {
            showLoginToast();
            return;
          }
          toRoute(
            Routes.details,
            arguments: DetailsPageArgument(galleryUrl: galleryUrl),
            offAllBefore: false,
            preventDuplicates: false,
          );
        },
        isShort: true,
      );
    } else if (galleryImagePageUrl != null) {
      snack(
        'galleryUrlDetected'.tr,
        '${'galleryUrlDetectedHint'.tr}: ${galleryImagePageUrl.url}',
        onPressed: () {
          if (!galleryImagePageUrl.isEH && !userSetting.hasLoggedIn()) {
            showLoginToast();
            return;
          }
          toRoute(
            Routes.imagePage,
            arguments: GalleryImagePageArgument(galleryImagePageUrl: galleryImagePageUrl),
            offAllBefore: false,
          );
        },
        isShort: true,
      );
    }
  }
}
