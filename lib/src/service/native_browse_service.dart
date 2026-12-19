import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart' show DeepCollectionEquality, IterableExtension;
import 'package:dio/dio.dart' show DioException;
import 'package:extended_image/extended_image.dart' show getNetworkImageData;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/ui_config.dart';
import '../widget/native_section_header.dart';
import '../consts/eh_consts.dart';
import '../consts/locale_consts.dart';
import '../model/gallery.dart';
import '../model/gallery_history_model.dart';
import '../model/gallery_image.dart';
import '../model/gallery_page.dart';
import '../model/gallery_url.dart';
import '../model/gallery_image_page_url.dart';
import '../pages/gallery_image/gallery_image_page_logic.dart';
import '../model/read_page_info.dart';
import '../model/search_config.dart';
import '../network/eh_request.dart';
import '../pages/base/base_page_logic.dart';
import '../pages/details/detail_presentation.dart';
import '../pages/details/details_page_logic.dart';
import '../pages/details/native_detail_content.dart';
import '../pages/download/download_base_page.dart';
import '../pages/favorite/favorite_page_logic.dart';
import '../pages/gallery/simple/gallery_page_logic.dart';
import '../pages/home_page.dart' show fullScreen;
import '../pages/popular/popular_page_logic.dart';
import '../pages/ranklist/ranklist_page_logic.dart';
import '../pages/ranklist/ranklist_page_state.dart';
import '../pages/watched/watched_page_logic.dart';
import '../routes/routes.dart';
import '../setting/download_setting.dart';
import '../setting/favorite_setting.dart';
import '../setting/preference_setting.dart';
import '../setting/user_setting.dart';
import '../utils/convert_util.dart';
import '../utils/date_util.dart';
import '../utils/eh_spider_parser.dart';
import '../utils/route_util.dart';
import '../widget/loading_state_indicator.dart';
import '../widget/native_glass_rail.dart';
import '../widget/native_uikit_menu.dart' show NativeSettingHostScope;
import '../widget/native_window_chrome.dart' show nativeReturnTitle;
import 'archive_download_service.dart';
import 'gallery_download/download_path_resolver.dart';
import 'gallery_download/gallery_download_service.dart';
import 'gallery_search_service.dart';
import 'history_service.dart';
import 'quick_search_service.dart';
import 'log.dart';
import 'search_history_service.dart';

/// Supplies data to the native browsing stack without creating Flutter routes.
class NativeBrowseService {
  static const _channel = MethodChannel('jhentai/native_browse');
  static final _lists = <String, BasePageLogic>{};
  static final _historySnapshots = <String, ({int revision, int pageCount, int page})>{};
  static final _imageSearchUrls = <String, String>{};
  static final _homeShelves = <String, Map<String, List<Gallery>>>{};
  static final _details = <String, DetailsPageLogic>{};
  static final _detailLoads = <(String, bool, bool, bool), Future<Map<String, Object?>?>>{};
  static final _preparedReads = <String, ReadPageInfo>{};
  static final nativeSettingSubpages = ValueNotifier<List<({String id, String route, Widget widget})>>(const []);
  static final _settingSubpageActions = <String, ValueChanged<String>>{};
  static final _settingSubpagePayloads = <String, Map<String, Object?>>{};
  static final _settingSubpageEquality = const DeepCollectionEquality();
  static Route<dynamic>? _backingSettingRoute;
  static bool _presented = false;
  static bool _switchingRoute = false;
  static final _sectionCenter = ValueNotifier<double>(48);

  static const Set<String> _nativeSettingSubpageRoutes = {
    Routes.settingAccount,
    Routes.settingEH,
    Routes.settingStyle,
    Routes.settingRead,
    Routes.settingPreference,
    Routes.settingNetwork,
    Routes.settingDownload,
    Routes.settingPerformance,
    Routes.settingMouseWheel,
    Routes.settingAdvanced,
    Routes.settingSecurity,
    Routes.settingAbout,
    Routes.pageListStyle,
    Routes.logList,
    Routes.extraGalleryScanPath,
    Routes.archiveBotSettings,
    Routes.settingCloud,
    Routes.configSync,
  };

  static bool isNativeSettingSubpageRoute(String routeName) => _nativeSettingSubpageRoutes.contains(routeName);

  static Future<void> pushNativeSettingSubpage(String routeName, {bool nested = true}) async {
    if (!_presented) return;
    try {
      await _channel.invokeMethod<void>('pushSettingSubpage', {
        'route': routeName,
        'title': _subpageTitleForRoute(routeName),
        'nested': nested,
      });
    } on MissingPluginException {
      // Only the supported Duo host manages a native browsing layer.
    }
  }

  static void publishSettingSubpage(
    String id,
    String title,
    List<Map<String, Object?>> rows,
    ValueChanged<String> select,
  ) {
    _settingSubpageActions[id] = select;
    final payload = <String, Object?>{
      'id': id,
      'title': title,
      'rows': rows,
      'choiceIcon': nativeIcon(Icons.arrow_drop_down),
    };
    final previous = _settingSubpagePayloads[id];
    if (previous != null && _settingSubpageEquality.equals(previous, payload)) {
      return;
    }
    _settingSubpagePayloads[id] = payload;
    scheduleMicrotask(() {
      if (!_presented || !identical(_settingSubpagePayloads[id], payload)) return;
      unawaited(_channel.invokeMethod<void>('settingSubpageRows', payload).catchError((Object _) {}));
    });
  }

  static Route<dynamic>? get backingSettingRoute => _backingSettingRoute;
  static void clearBackingSettingRoute(Route<dynamic> route) {
    if (identical(_backingSettingRoute, route)) {
      _backingSettingRoute = null;
    }
  }

  static bool get isActive => _presented;
  static bool get _isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static Future<bool> start(BuildContext context) async {
    if (!_isIOS) return false;
    if (_presented) return true;
    final localizations = MaterialLocalizations.of(context);
    _channel.setMethodCallHandler(_receive);
    try {
      _presented = await _channel.invokeMethod<bool>('start', {
            'palette': _palette(Theme.of(context), UIConfig.backGroundColor(context)),
            'home': 'home'.tr,
            'search': 'search'.tr,
            'history': 'history'.tr,
            'quickSearch': 'quickSearch'.tr,
            'noData': 'noData'.tr,
            'retry': 'retry'.tr,
            'cancel': 'cancel'.tr,
            'confirm': 'OK'.tr,
            'submit': 'submit'.tr,
            'chooseGroup': 'chooseGroup'.tr,
            'originalImages': 'downloadOriginalImage'.tr,
            'favorite': 'favorite'.tr,
            'favoriteNote': 'addNoteHint'.tr,
            'chooseFavorite': 'chooseFavorite'.tr,
            'rememberFavorite': 'asYourDefault'.tr,
            'removeFavorite': 'delete'.tr,
            'rating': 'rating'.tr,
            'reUnlock': 'reUnlock'.tr,
            'allComments': 'allComments'.tr,
            'loginRequired': 'needLoginToOperate'.tr,
            'back': 'back'.tr,
            'more': localizations.moreButtonTooltip,
            'refresh': 'refresh'.tr,
            'share': 'share'.tr,
            'download': 'download'.tr,
            'setting': 'setting'.tr,
            'ranklist': 'ranklist'.tr,
            'popular': 'popular'.tr,
            'watched': 'watched'.tr,
            'latest': 'newest'.tr,
            for (final key in [
              'addQuickSearch',
              'updateQuickSearch',
              'delete',
              'pleaseInputValidName',
              'image',
              'fileSearchFailed',
              'newComment',
              'edit',
              'commentTooShort',
              'deleteUpdatingDependentHint',
              'addTag',
              'torrent',
              'blockThisGallery',
              'resetReadProgress',
              'updateComment',
              'blockUser',
              'success',
              'voteCommentFailed',
            ])
              key: key.tr,
            'returnLabel': nativeReturnTitle(context),
            'voteUp': switch (Localizations.localeOf(context).languageCode) { 'zh' => '赞成', _ => 'Upvote' },
            'voteDown': switch (Localizations.localeOf(context).languageCode) { 'zh' => '反对', _ => 'Downvote' },
            'jump': 'jump'.tr,
            'filter': 'filter'.tr,
            'keyword': 'keyword'.tr,
            'orderBy': 'orderBy'.tr,
            'reset': 'reset'.tr,
            'favoriteCategories': favoriteSetting.favoriteTagNames.toList(),
            for (final item in RanklistType.values) item.name: item.name.tr,
            for (final item in FavoriteSortOrder.values) item.name: item.name.tr,
            ..._navigationSettings(),
            'sections': [
              for (final (id, label, symbol) in _drawerSections) {'id': id, 'title': label.tr, 'symbol': symbol},
            ],
          }) ??
          false;
    } on MissingPluginException {
      return false;
    }
    if (_presented) {
      unawaited(DownloadPage.warmUp());
    }
    return _presented;
  }

  static Future<bool> stop() async {
    if (!_presented) return false;
    await _channel.invokeMethod<void>('stop', const {});
    _presented = false;
    nativeSettingSubpages.value = const [];
    _settingSubpageActions.clear();
    _settingSubpagePayloads.clear();
    return false;
  }

  static Future<void> updateNavigationSettings() async {
    if (_presented) await _channel.invokeMethod<void>('navigationSettings', _navigationSettings());
  }

  static Future<void> updatePalette(BuildContext context) async {
    if (!_presented) return;
    final palette = _palette(Theme.of(context), UIConfig.backGroundColor(context));
    await _channel.invokeMethod<void>('updatePalette', {'palette': palette});
  }

  static Future<void> setFlutterCover({bool? route, bool? lock, bool? privacy, String? routeName}) async {
    if (!_isIOS) return;
    try {
      await _channel.invokeMethod<void>('setFlutterCover', {
        if (route != null) 'route': route,
        if (route != null) 'routeName': routeName,
        if (lock != null) 'lock': lock,
        if (privacy != null) 'privacy': privacy,
      });
    } on MissingPluginException {
      // Only the supported Duo host manages a native browsing layer.
    }
  }

  static const _settingEntries = [
    (label: 'account', subpageTitle: 'accountSetting', route: Routes.settingAccount, symbol: 'person.crop.circle.fill'),
    (label: 'EH', subpageTitle: 'ehSetting', route: Routes.settingEH, symbol: 'face.smiling.fill'),
    (label: 'style', subpageTitle: 'styleSetting', route: Routes.settingStyle, symbol: 'paintpalette.fill'),
    (label: 'read', subpageTitle: 'readSetting', route: Routes.settingRead, symbol: 'book.fill'),
    (label: 'preference', subpageTitle: 'preferenceSetting', route: Routes.settingPreference, symbol: 'star.fill'),
    (label: 'network', subpageTitle: 'networkSetting', route: Routes.settingNetwork, symbol: 'wifi'),
    (label: 'download', subpageTitle: 'downloadSetting', route: Routes.settingDownload, symbol: 'arrow.down.circle.fill'),
    (label: 'performance', subpageTitle: 'performanceSetting', route: Routes.settingPerformance, symbol: 'bolt.fill'),
    (label: 'mouseWheel', subpageTitle: 'mouseWheelSetting', route: Routes.settingMouseWheel, symbol: 'computermouse.fill'),
    (label: 'advanced', subpageTitle: 'advancedSetting', route: Routes.settingAdvanced, symbol: 'gearshape.fill'),
    (label: 'security', subpageTitle: 'securitySetting', route: Routes.settingSecurity, symbol: 'lock.shield.fill'),
    (label: 'about', subpageTitle: 'JHenTai', route: Routes.settingAbout, symbol: 'info.circle.fill'),
  ];

  static String _subpageTitleForRoute(String route) {
    for (final entry in _settingEntries) {
      if (entry.route == route) {
        return entry.subpageTitle == 'JHenTai' ? 'JHenTai' : entry.subpageTitle.tr;
      }
    }
    return switch (route) {
      Routes.pageListStyle => 'pageListStyle'.tr,
      Routes.logList => 'logList'.tr,
      Routes.extraGalleryScanPath => 'extraGalleryScanPath'.tr,
      Routes.archiveBotSettings => 'archiveBotSettings'.tr,
      Routes.settingCloud => 'cloud'.tr,
      Routes.configSync => 'configSync'.tr,
      _ => '',
    };
  }

  static List<Map<String, Object?>> _settingRows() {
    final loggedIn = userSetting.hasLoggedIn();
    return [
      for (final entry in _settingEntries)
        if (entry.route != Routes.settingEH || loggedIn)
          {
            'id': entry.route,
            'title': entry.label.tr,
            'subpageTitle': entry.subpageTitle == 'JHenTai' ? 'JHenTai' : entry.subpageTitle.tr,
            'symbol': entry.symbol,
          },
    ];
  }

  static Map<String, Object?> _navigationSettings() => {
        'backEnabled': preferenceSetting.enableSwipeBackGesture.value,
        'showTabs': preferenceSetting.hideBottomBar.isFalse,
        'rightDrawer': preferenceSetting.enableQuickSearchDrawerGesture.value,
        'drawerWidth': preferenceSetting.drawerGestureEdgeWidth.value,
        'returnMode': preferenceSetting.hideScroll2TopButton.value.name,
        'simpleDashboardMode': preferenceSetting.simpleDashboardMode.value,
        'settingRows': _settingRows(),
      };

  static const _drawerSections = [
    ('home', 'home', 'house.fill'),
    ('search', 'search', 'magnifyingglass'),
    ('ranklist', 'ranklist', 'chart.bar.fill'),
    ('popular', 'popular', 'flame.fill'),
    ('favorite', 'favorite', 'heart.fill'),
    ('watched', 'watched', 'eye.fill'),
    ('history', 'history', 'clock.fill'),
    ('download', 'download', 'arrow.down.circle.fill'),
    ('setting', 'setting', 'gearshape.fill'),
  ];

  static Map<String, Object?> _palette(ThemeData theme, Color background) {
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final pureBlack = isDark && background.toARGB32() == 0xFF000000;
    final shadow = pureBlack
        ? scheme.onSurface.withValues(alpha: 0.30)
        : scheme.onSurface.withValues(alpha: 0.20);
    return {
      'dark': isDark,
      'pureBlack': pureBlack,
      'background': background.toARGB32(),
      'surface': (theme.cardTheme.color ?? scheme.surfaceContainerLow).toARGB32(),
      'shadow': shadow.toARGB32(),
      'foreground': scheme.onSurface.toARGB32(),
      'secondary': scheme.onSurfaceVariant.toARGB32(),
      'accent': scheme.primary.toARGB32(),
      'divider': theme.dividerColor.toARGB32(),
      'coverFill': scheme.surfaceContainerHighest.toARGB32(),
      'tagFill': scheme.surfaceContainerHigh.toARGB32(),
      'tagInk': scheme.onSurfaceVariant.toARGB32(),
      'star': UIConfig.galleryRatingStarColor.toARGB32(),
      'starIcons': [nativeIcon(Icons.star), nativeIcon(Icons.star_half), nativeIcon(Icons.star_border)],
      'emptyStar': scheme.outline.toARGB32(),
    };
  }

  static Future<Object?> _receive(MethodCall call) async {
    final args = Map<String, Object?>.from(call.arguments as Map);
    final id = args['id'] as String?;
    try {
      switch (call.method) {
        case 'list':
          return await _loadList(_BrowseListRequest.fromMessage(args));
        case 'searchHistory':
          return [
            for (final entry in searchHistoryService.histories)
              {'query': entry.rawKeyword, 'title': entry.translatedKeyword ?? entry.rawKeyword},
          ];
        case 'quickSearches':
          return _quickSearches();
        case 'quickSearchForm':
          final name = args['name'] as String?;
          final config = quickSearchService.quickSearchConfigs[name] ?? (name == null ? _lists[id]?.state.searchConfig : null);
          return _searchForm(config ?? SearchConfig(), mode: name == null ? 'add' : 'edit', name: name);
        case 'saveQuickSearch':
          final config = SearchConfig.fromJson(Map<String, dynamic>.from(args['config'] as Map));
          final error = await quickSearchService.saveQuickSearch(
            (args['name'] as String).trim(),
            config,
            previousName: args['previousName'] as String?,
          );
          return {'error': error, 'rows': _quickSearches()};
        case 'deleteQuickSearch':
          await quickSearchService.removeQuickSearch(args['name'] as String);
          return {'rows': _quickSearches()};
        case 'reorderQuickSearch':
          await quickSearchService.reOrderQuickSearch(args['from'] as int, args['to'] as int);
          return _quickSearches();
        case 'filterForm':
          final config = _lists[id]?.state.searchConfig ??
              await GallerySearchService.loadConfig(GallerySearchService.searchConfigKey) ??
              SearchConfig();
          return _searchForm(config);
        case 'imageSearch':
          final result = await FilePicker.platform.pickFiles(type: FileType.image, allowCompression: false, compressionQuality: 0);
          final file = result?.files.firstOrNull;
          if (file?.path case final String path) {
            return await ehRequest.requestLookup(imagePath: path, imageName: file!.name, parser: EHSpiderParser.imageLookup2RedirectUrl);
          }
          return null;
        case 'searchCompletions':
          final keyword = args['keyword'] as String;
          final matches = await GallerySearchService.suggestTags(keyword);
          return [
            for (final match in matches)
              {
                'tag': match.tagData.toJson(),
                'raw': '${match.tagData.namespace}:${match.tagData.key}',
                'title': match.tagData.tagName ?? '${match.tagData.namespace}:${match.tagData.key}',
                'query': '${keyword.substring(0, match.matchStart)}${match.operator ?? ''}'
                    '${match.tagData.namespace}:"${match.tagData.key}\$" ',
              },
          ];
        case 'homeShelf':
          return await _loadHomeShelf(id!, args['section'] as String);
        case 'deleteHistory':
          final gid = args['gid'] as int?;
          if (gid != null) {
            await historyService.delete(gid);
            final logic = _lists[id];
            if (logic != null) {
              logic.state.galleries.removeWhere((g) => g.gid == gid);
              if (logic.state.galleries.isEmpty) {
                logic.state.loadingState = LoadingState.noData;
              }
              return _listPacket(logic);
            }
          }
          return null;
        case 'clearHistory':
          await historyService.deleteAll();
          final logic = _lists[id];
          if (logic != null) {
            logic.state.galleries.clear();
            logic.state.nextGid = null;
            logic.state.loadingState = LoadingState.noData;
            return {..._listPacket(logic), 'historyPageCount': 0, 'historyPage': 0};
          }
          return null;
        case 'home':
          if (!_switchingRoute) {
            _switchingRoute = true;
            try {
              Get.until((route) => route.settings.name == Routes.home || route.isFirst);
            } finally {
              _switchingRoute = false;
            }
          }
          return null;
        case 'sectionHeader':
          _sectionCenter.value = (args['center'] as num).toDouble();
          return null;
        case 'section':
          final route = switch (args['name']) {
            'ranklist' => Routes.ranklist,
            'popular' => Routes.popular,
            'favorite' => Routes.favorite,
            'watched' => Routes.watched,
            'history' => Routes.history,
            'download' => Routes.download,
            'setting' => Routes.setting,
            _ => throw ArgumentError.value(args['name'], 'section'),
          };
          if (_switchingRoute) return _navigationSettings();
          _switchingRoute = true;
          try {
            if (args['center'] is num && (route == Routes.download || route == Routes.setting)) {
              _sectionCenter.value = (args['center'] as num).toDouble();
              final page = Routes.pages.firstWhere((entry) => entry.name == route);
              final root = GetPageRoute<void>(
                settings: RouteSettings(name: route),
                routeName: route,
                transitionDuration: Duration.zero,
                transition: Transition.noTransition,
                popGesture: false,
                page: () => NativeSectionHeader(notifier: _sectionCenter, child: page.page()),
              );
              unawaited(Get.key.currentState!.pushAndRemoveUntil<void>(root, (r) => r.settings.name == Routes.home || r.isFirst));
            } else if (args['replaceSection'] == true && Get.currentRoute != Routes.home) {
              if (Get.currentRoute == route) return _navigationSettings();
              unawaited(Get.offNamedUntil(route, (r) => r.settings.name == Routes.home || r.isFirst));
            } else {
              final push = toRoute(route, id: fullScreen);
              if (push != null) unawaited(push);
            }
          } finally {
            _switchingRoute = false;
          }
          // Let the root route observer and first layout finish before UIKit starts the slide.
          if (args['center'] is num) await WidgetsBinding.instance.endOfFrame;
          return _navigationSettings();
        case 'openSettingSubpage':
          final subpageId = args['id'] as String?;
          final targetRoute = args['route'] as String?;
          if (subpageId == null || subpageId.isEmpty || targetRoute == null || targetRoute.isEmpty) return null;
          final pageEntry = Routes.pages.firstWhereOrNull((entry) => entry.name == targetRoute);
          if (pageEntry == null) return null;
          final existing = nativeSettingSubpages.value;
          if (!existing.any((item) => item.id == subpageId)) {
            nativeSettingSubpages.value = [
              ...existing,
              (id: subpageId, route: targetRoute, widget: pageEntry.page()),
            ];
          }
          await WidgetsBinding.instance.endOfFrame;
          return _settingSubpagePayloads[subpageId];
        case 'settingSubpageAction':
          final subpageId = args['id'] as String?;
          final action = args['action'] as String?;
          if (subpageId != null && action != null) {
            _settingSubpageActions[subpageId]?.call(action);
          }
          return null;
        case 'closeSettingSubpage':
          final subpageId = args['id'] as String?;
          if (subpageId != null) {
            _settingSubpageActions.remove(subpageId);
            _settingSubpagePayloads.remove(subpageId);
            final current = nativeSettingSubpages.value;
            if (current.any((item) => item.id == subpageId)) {
              nativeSettingSubpages.value = current.where((item) => item.id != subpageId).toList(growable: false);
            }
          }
          return null;
        case 'closeList':
          _imageSearchUrls.remove(id);
          _homeShelves.remove(id);
          _historySnapshots.remove(id);
          _lists.remove(id)?.onClose();
        case 'detail':
          return await _loadDetail(id!, args);
        case 'detailAction':
          return await _detailAction(id!, args);
        case 'detailAuxiliary':
          return await _detailAuxiliary(id!, args);
        case 'detailFavoriteNote':
          final logic = _details[id];
          if (logic != null && userSetting.hasLoggedIn()) {
            return (await logic.loadFavoriteNote()).note;
          }
        case 'closeDetail':
          _preparedReads.remove(id);
          _details.remove(id)?.onClose();
        case 'image':
          return await _loadImage(_image(id!, args['source'] as String));
        case 'read':
          final logic = _details[id];
          if (logic == null) return null;
          final info = args['prepared'] == true ? _preparedReads.remove(id) : await logic.prepareReadPage(args['index'] as int?);
          if (info != null && identical(_details[id], logic)) {
            await toRoute(Routes.read, arguments: info);
          }
          if (identical(_details[id], logic)) {
            return await _detailSnapshot(logic, compact: args['compact'] != false);
          }
        default:
          throw MissingPluginException(call.method);
      }
      return null;
    } on MissingPluginException {
      rethrow;
    } catch (error, stack) {
      log.error('Native browsing ${call.method}', error, stack);
      throw PlatformException(code: 'native_browse', message: 'retry'.tr);
    }
  }

  static bool hasActiveFilters(SearchConfig config) {
    final defaults = SearchConfig(searchType: config.searchType).toJson();
    return config.toJson().entries.any((entry) => switch (entry.key) {
          'keyword' => false,
          'tags' => config.tags?.isNotEmpty == true,
          _ => entry.value != defaults[entry.key],
        });
  }

  static List<Map<String, Object?>> _quickSearches() => [
        for (final entry in quickSearchService.quickSearchConfigs.entries)
          {'name': entry.key, 'query': entry.value.computeFullKeywordsWithLanguage().trim()},
      ];

  static Future<({bool handled, SearchConfig? config})> editFilter(SearchConfig config) async {
    if (!_presented) return (handled: false, config: null);
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('presentSearchForm', _searchForm(config));
      return (handled: true, config: result == null ? null : SearchConfig.fromJson(result));
    } on MissingPluginException {
      return (handled: false, config: null);
    }
  }

  static Map<String, Object?> _searchForm(SearchConfig config, {String mode = 'filter', String? name}) {
    Map<String, Object?> option(Object value, String title) => {'value': value, 'title': title};
    const categories = {
      'includeDoujinshi': 'Doujinshi',
      'includeManga': 'Manga',
      'includeArtistCG': 'Artist CG',
      'includeGameCg': 'Game CG',
      'includeWestern': 'Western',
      'includeNonH': 'Non-H',
      'includeImageSet': 'Image Set',
      'includeCosplay': 'Cosplay',
      'includeAsianPorn': 'Asian Porn',
      'includeMisc': 'Misc',
    };
    const switches = {
      'searchExpungedGalleries': 'onlySearchExpungedGalleries',
      'onlyShowGalleriesWithTorrents': 'onlyShowGalleriesWithTorrents',
      'disableFilterForLanguage': 'disableFilterForLanguage',
      'disableFilterForUploader': 'disableFilterForUploader',
      'disableFilterForTags': 'disableFilterForTags',
    };
    final context = Get.context;
    final palette = context == null ? null : _palette(Theme.of(context), UIConfig.backGroundColor(context));
    return {
      'mode': mode,
      'name': name,
      if (palette != null) 'palette': palette,
      'config': jsonDecode(jsonEncode(config)),
      'defaults': jsonDecode(jsonEncode(SearchConfig(searchType: config.searchType))),
      'title': (mode == 'add'
              ? 'addQuickSearch'
              : mode == 'edit'
                  ? 'updateQuickSearch'
                  : 'filter')
          .tr,
      'labels': {
        for (final key in [
          'quickSearchName',
          'keyword',
          'language',
          'category',
          'pagesBetween',
          'minimumRating',
          'favorite',
          'cancel',
          'reset',
          'delete',
          'nope',
          'tag',
          'pleaseInputValidName',
          'retry',
        ])
          key: key.tr,
        'confirm': 'OK'.tr,
        for (final entry in switches.entries) entry.key: entry.value.tr,
        'pageAtLeast': '${'pagesBetween'.tr} · ≥',
        'pageAtMost': '${'pagesBetween'.tr} · ≤',
      },
      'types': [
        for (final type in [SearchType.gallery, SearchType.favorite, SearchType.watched]) option(type.index, type.name.tr)
      ],
      'favoriteType': SearchType.favorite.index,
      'categories': categories,
      'categoryColors': {
        for (final entry in categories.entries)
          if (UIConfig.galleryCategoryColor[entry.value] case final color?) entry.key: color.toARGB32(),
      },
      'favoriteCategories': [
        option(-1, 'nope'.tr),
        for (final (index, name) in favoriteSetting.favoriteTagNames.indexed) option(index, name),
      ],
      'favoriteCategoryColors': [
        for (final color in UIConfig.favoriteTagColor) color.toARGB32(),
      ],
      'languages': [
        option('', 'nope'.tr),
        for (final language in LocaleConsts.language2Abbreviation.keys)
          if (language != 'japanese') option(language, language.capitalizeFirst!),
      ],
    };
  }

  static Future<Map<String, Object?>> _loadList(_BrowseListRequest request) async {
    final previous = _lists[request.id];
    final logic = request.command == _BrowseListCommand.start
        ? switch (request.source) {
            _BrowseSearchSource.favorite => FavoritePageLogic(),
            _BrowseSearchSource.popular => PopularPageLogic(),
            _BrowseSearchSource.watched => WatchedPageLogic(),
            _ => GalleryPageLogic(),
          }
        : previous;
    if (logic == null) {
      throw StateError('No search session for ${request.command.name}');
    }

    if (request.command == _BrowseListCommand.start) {
      _lists[request.id] = logic;
      previous?.onClose();
      try {
        final config = await _resolveListConfig(request, previous);
        if (!identical(_lists[request.id], logic)) {
          return _listPacket(logic);
        }
        logic.state.searchConfig = config;
        logic.state.searchConfigInitCompleter.complete();
        if (request.source == _BrowseSearchSource.image) {
          _imageSearchUrls[request.id] = request.options['imageUrl'] as String;
        } else {
          _imageSearchUrls.remove(request.id);
        }
        if (request.source.recordsHistory) {
          unawaited(GallerySearchService.recordHistory(config).catchError((Object error, StackTrace stack) {
            log.error('Record search history', error, stack);
          }));
        }
      } catch (_) {
        if (identical(_lists[request.id], logic)) {
          _lists.remove(request.id)?.onClose();
        }
        rethrow;
      }
    }

    final next = request.command == _BrowseListCommand.next;
    final cursor = logic.state.nextGid;
    if (next && cursor == null) {
      return _listPacket(logic);
    }

    if (request.source == _BrowseSearchSource.ranklist) {
      final type = RanklistType.values.byName(request.options['rankType'] as String);
      final index = next ? int.parse(cursor!) : request.options['rankPage'] as int? ?? 0;
      final result = await RanklistPageLogic.requestPage(type, index);
      if (identical(_lists[request.id], logic)) {
        await logic.applyGalleryPage(
          GalleryPageInfo(galleries: result[0] as List<Gallery>, nextGid: result[3]?.toString()),
          replace: !next,
        );
      }
      return {..._listPacket(logic), 'rankPageCount': result[1], 'rankPage': index};
    }

    if (request.source == _BrowseSearchSource.historyPage) {
      final hasExplicitPage = request.options['historyPage'] is int;
      final cached = _historySnapshots[request.id];
      if (!next &&
          !hasExplicitPage &&
          cached != null &&
          cached.revision == historyService.revision &&
          logic.state.galleries.isNotEmpty) {
        return {..._listPacket(logic), 'historyPageCount': cached.pageCount, 'historyPage': cached.page};
      }
      final currentRevision = historyService.revision;
      final pageCount = await historyService.getPageCount();
      final requestedPage = next ? (int.tryParse(cursor ?? '') ?? 0) : (request.options['historyPage'] as int? ?? 0);
      final index = pageCount <= 0 ? 0 : requestedPage.clamp(0, pageCount - 1);
      final models = pageCount <= 0 ? const <GalleryHistoryModel>[] : await historyService.getByPageIndex(index);
      final galleries = models.map(galleryHistoryModel2Gallery).toList();
      final nextIndex = pageCount > 0 && index + 1 < pageCount ? '${index + 1}' : null;
      if (identical(_lists[request.id], logic)) {
        await logic.applyGalleryPage(
          GalleryPageInfo(galleries: galleries, nextGid: nextIndex),
          replace: !next,
          preloadCovers: false,
        );
        _historySnapshots[request.id] = (revision: currentRevision, pageCount: pageCount, page: index);
      }
      return {..._listPacket(logic), 'historyPageCount': pageCount, 'historyPage': index};
    }

    final filter = request.options['config'];
    if (request.command != _BrowseListCommand.start && filter is Map) {
      final updated = SearchConfig.fromJson(Map<String, dynamic>.from(filter));
      logic.state.searchConfig = updated;
      _imageSearchUrls.remove(request.id);
      await _saveFilters(request.source, logic, updated);
    }
    if (logic.autoLoadNeedLogin && !userSetting.hasLoggedIn()) {
      return {..._listPacket(logic), 'cards': <Object>[], 'loading': LoadingState.noData.name, 'emptyLabel': 'needLoginToOperate'.tr};
    }

    if (logic is FavoritePageLogic) {
      await _applyFavoriteOptions(logic, request.options);
    }
    final chosenDate = DateTime.tryParse(request.options['seek'] as String? ?? '');
    final nextGid = next ? cursor : (chosenDate != null ? logic.state.nextGid : null);
    final prevGid = chosenDate != null ? logic.state.prevGid : null;
    final redirect = _imageSearchUrls[request.id];
    final page = redirect == null
        ? await logic.getGalleryPage(nextGid: nextGid, prevGid: prevGid, seek: chosenDate)
        : await GallerySearchService.requestPage(
            config: logic.state.searchConfig,
            redirectUrl: redirect,
            nextGid: nextGid,
            prevGid: prevGid,
            seek: chosenDate,
          );
    if (identical(_lists[request.id], logic)) {
      await logic.applyGalleryPage(page, replace: !next);
    }
    return _listPacket(logic);
  }

  static Future<void> _saveFilters(_BrowseSearchSource source, BasePageLogic logic, SearchConfig config) async {
    if (logic is FavoritePageLogic) {
      await logic.saveSearchConfig(config);
    } else if (logic is WatchedPageLogic) {
      await logic.saveSearchConfig(config);
    } else if (source == _BrowseSearchSource.home) {
      await GallerySearchService.saveConfig(GallerySearchService.dashboardConfigKey, config);
    } else {
      await GallerySearchService.saveConfig(GallerySearchService.searchConfigKey, config.copyWith(keyword: '', tags: []));
    }
  }

  static Future<void> _applyFavoriteOptions(FavoritePageLogic logic, Map<String, Object?> options) async {
    if (options['favoriteOrder'] case final String order) {
      try {
        await ehRequest.requestChangeFavoriteSortOrder(
          FavoriteSortOrder.values.byName(order),
          parser: EHSpiderParser.galleryPage2GalleryPageInfo,
        );
      } on DioException catch (error) {
        // Some domain-fronted requests set the sort cookie, then fail on redirect.
        if (error.response?.statusCode != 403 || error.response!.redirects.isEmpty) rethrow;
      }
    }
  }

  static Future<SearchConfig> _resolveListConfig(_BrowseListRequest request, BasePageLogic? previous) async {
    if (request.options['config'] case final Map config) {
      return SearchConfig.fromJson(Map<String, dynamic>.from(config));
    }
    if (request.source == _BrowseSearchSource.ranklist ||
        request.source == _BrowseSearchSource.image ||
        request.source == _BrowseSearchSource.historyPage) return SearchConfig();
    if (request.source == _BrowseSearchSource.popular) return SearchConfig(searchType: SearchType.popular);
    if (request.source == _BrowseSearchSource.favorite) {
      return previous?.state.searchConfig ??
          await GallerySearchService.loadConfig('FavoritePageLogic') ??
          SearchConfig(searchType: SearchType.favorite);
    }
    if (request.source == _BrowseSearchSource.watched) {
      return previous?.state.searchConfig ??
          await GallerySearchService.loadConfig('WatchedPageLogic') ??
          SearchConfig(searchType: SearchType.watched);
    }
    if (request.source == _BrowseSearchSource.home) {
      return await GallerySearchService.loadConfig(GallerySearchService.dashboardConfigKey) ?? SearchConfig();
    }
    if (request.source == _BrowseSearchSource.quickSearch) {
      final preset = quickSearchService.quickSearchConfigs[request.presetName];
      if (preset == null) {
        throw StateError('Quick search was removed');
      }
      return preset.copyWith();
    }

    final current = previous?.state;
    final saved = current != null && current.searchConfigInitCompleter.isCompleted
        ? current.searchConfig
        : await GallerySearchService.loadConfig(GallerySearchService.searchConfigKey) ?? SearchConfig();
    // Typing edits the active form. A tag or history item starts a search
    // using the configured inheritance behaviour.
    final behaviour = request.source == _BrowseSearchSource.text && current?.searchConfigInitCompleter.isCompleted == true
        ? SearchBehaviour.inheritAll
        : preferenceSetting.searchBehaviour.value;
    return GallerySearchService.resolve(
      saved,
      keyword: request.keyword,
      behaviour: behaviour,
      clearTagsForPartialSearch: current != null,
    );
  }

  static Future<List<Map<String, Object?>>> _loadHomeShelf(String id, String section) async {
    final shelves = _homeShelves.putIfAbsent(id, () => {});
    final items = switch (section) {
      'ranklist' => (await RanklistPageLogic.requestPage(RanklistType.day, 0)).first as List<Gallery>,
      'popular' => (await ehRequest.requestGalleryPage(
          url: EHConsts.EPopular,
          parser: EHSpiderParser.galleryPage2GalleryPageInfo,
        ))
            .galleries,
      _ => throw ArgumentError.value(section, 'section'),
    };
    final logic = GalleryPageLogic();
    try {
      final galleries = await logic.postHandleNewGalleries(items, cleanDuplicate: false);
      if (!identical(_homeShelves[id], shelves)) return [];
      shelves[section] = galleries.take(10).toList();
      return shelves[section]!.map(_galleryCard).toList();
    } finally {
      logic.onClose();
    }
  }

  static Gallery? _galleryInList(String? id, String url) =>
      _lists[id]?.state.galleries.firstWhereOrNull((item) => item.galleryUrl.url == url) ??
      _homeShelves[id]?.values.expand((galleries) => galleries).firstWhereOrNull((item) => item.galleryUrl.url == url);

  static Map<String, Object?> _listPacket(BasePageLogic logic) => {
        'filterActive': logic.state.searchConfigInitCompleter.isCompleted && hasActiveFilters(logic.state.searchConfig),
        'count': logic.state.totalCount?.toPrintString(),
        'query': logic.state.searchConfigInitCompleter.isCompleted
            ? logic.state.searchConfig.computeFullKeywordsWithLanguage().trim()
            : null,
        'loading': logic.state.loadingState.name,
        'cards': logic.state.galleries.map(_galleryCard).toList(),
        if (logic is FavoritePageLogic) ...{
          'favoriteCategory': logic.state.searchConfig.searchFavoriteCategoryIndex,
          'favoriteCategories': favoriteSetting.favoriteTagNames.toList(),
          'favoriteOrder': logic.state.favoriteSortOrder?.name,
        },
      };

  static String _displayDate(Gallery gallery) {
    if (preferenceSetting.showUtcTime.value || gallery.publishTime.isEmpty) {
      return gallery.publishTime;
    }
    try {
      return DateUtil.transformUtc2LocalTimeString(gallery.publishTime);
    } on FormatException {
      return gallery.publishTime;
    }
  }

  static Map<String, Object?> _galleryCard(Gallery gallery) => {
        'id': gallery.galleryUrl.url,
        'gid': gallery.gid,
        'title': gallery.title,
        'uploader': gallery.uploader,
        'cover': gallery.blockedByLocalRules ? null : gallery.cover.url,
        'blocked': gallery.blockedByLocalRules,
        'category': gallery.category,
        'categoryColor': UIConfig.galleryCategoryColor[gallery.category]?.toARGB32(),
        'language': LocaleConsts.language2Abbreviation[gallery.language],
        'pages': gallery.pageCount == null ? null : '${gallery.pageCount}P',
        'rating': gallery.rating,
        'rated': gallery.hasRated,
        'time': _displayDate(gallery),
        'expunged': gallery.isExpunged,
        'favoriteColor': gallery.isFavorite ? UIConfig.favoriteTagColor[gallery.favoriteTagIndex!].toARGB32() : null,
        'downloaded': galleryDownloadService.containGallery(gallery.gid) || archiveDownloadService.containArchive(gallery.gid),
        'tags': [
          for (final tag in gallery.tags.values.expand((row) => row))
            {'title': tag.tagData.tagName ?? tag.tagData.key, 'ink': tag.color?.toARGB32(), 'fill': tag.backgroundColor?.toARGB32()},
        ],
      };

  // A detail controller owns its read progress and pagination. Only share
  // identical in-flight calls within that controller, never across routes.
  static Future<Map<String, Object?>?> _loadDetail(String id, Map<String, Object?> args) {
    final key = (id, args['refresh'] == true, args['more'] == true, args['compact'] != false);
    return _detailLoads.putIfAbsent(key, () => _fetchDetail(id, args).whenComplete(() {
      _detailLoads.remove(key);
    }));
  }

  static Future<Map<String, Object?>?> _fetchDetail(String id, Map<String, Object?> args) async {
    var logic = _details[id];
    if (logic == null) {
      final url = GalleryUrl.parse(args['url'] as String);
      final galleryId = args['list'] as String?;
      logic = DetailsPageLogic.preview()
        ..state.galleryUrl = url
        ..state.gallery = _galleryInList(galleryId, url.url);
      _details[id] = logic;
      if (galleryDownloadService.containGallery(url.gid)) {
        await logic.retainGalleryImages(url.gid);
      }
    }
    if (!identical(_details[id], logic)) {
      return null;
    }
    final state = logic.state;
    if (args['more'] == true && state.galleryDetails != null) {
      await logic.loadMoreThumbnails();
    } else {
      await logic.getDetails(useCacheIfAvailable: args['refresh'] != true);
    }
    if (!identical(_details[id], logic)) {
      return null;
    }
    return _detailSnapshot(logic, compact: args['compact'] != false);
  }

  static Future<Map<String, Object?>> _detailSnapshot(DetailsPageLogic logic, {required bool compact}) async {
    int readIndex = 0;
    try {
      readIndex = await logic.getReadIndexRecord();
    } catch (error, stack) {
      log.error('Read gallery progress', error, stack);
    }
    final presentation = GalleryDetailPresentation(logic, readIndex: readIndex);
    final archive = presentation.archiveStatus;
    final content = NativeDetailContent(
      presentation,
      compact: compact,
      interactiveActions: {
        GalleryDetailAction.read,
        GalleryDetailAction.download,
        GalleryDetailAction.favorite,
        if (logic.state.apikey != null) GalleryDetailAction.rating,
        if (archive != null) GalleryDetailAction.archive,
        GalleryDetailAction.similar,
        GalleryDetailAction.hh,
        GalleryDetailAction.torrent,
      },
      longPressActions: {GalleryDetailAction.favorite},
      tagContextMenu: false,
      showMetadataButton: false,
      includeCommentActions: true,
    );

    final groups = galleryDownloadService.allGroups;
    final defaultGroup = downloadSetting.defaultGalleryGroup.value ?? groups.firstOrNull ?? 'default'.tr;
    return {
      ...content.packet,
      'searches': content.searches,
      'newVersionUrl': logic.state.galleryDetails?.newVersionGalleryUrl?.url,
      'actionOptions': {
        'thumbnailPages': logic.state.galleryDetails?.thumbnailsPageCount,
        'canDelete': presentation.download != null || archive != null,
        'isUpdatingDependent': galleryDownloadService.isUpdatingDependent(logic.state.galleryUrl.gid),
        'hasHistory':
            logic.state.galleryDetails?.parentGalleryUrl != null || (logic.state.galleryDetails?.childrenGalleries?.isNotEmpty ?? false),
        'canTag': logic.state.apikey != null && logic.state.galleryDetails != null,
        'hasDetails': logic.state.galleryDetails != null,
        'loggedIn': userSetting.hasLoggedIn(),
        'downloadStatus': presentation.download?.downloadProgress.downloadStatus.name,
        'downloadGroups': <String>{...downloadSetting.preferredGalleryGroups.where(groups.contains), defaultGroup, ...groups}.toList(),
        'originalImages': downloadSetting.downloadOriginalImageByDefault.value,
        'favoriteIndex': presentation.favoriteIndex,
        'favoriteNames': favoriteSetting.favoriteTagNames.toList(),
        'usesDefaultFavorite': preferenceSetting.enableDefaultFavorite.isTrue && userSetting.defaultFavoriteIndex.value != null,
        'canRememberFavorite': preferenceSetting.enableDefaultFavorite.isTrue,
        'archiveStatus': archive?.name,
      },
    };
  }

  static Future<Map<String, Object?>?> _detailAction(String id, Map<String, Object?> args) async {
    final logic = _details[id];
    if (logic == null) return null;

    final action = GalleryDetailAction.values.byName(args['action'] as String);
    final presentation = GalleryDetailPresentation(logic);
    if (!presentation.control(action).enabled) return null;

    ReadPageInfo? preparedReader;
    Future<void> openReader(ReadPageInfo info) async {
      preparedReader = info;
    }

    String? message;
    switch (action) {
      case GalleryDetailAction.download:
        final group = args['group'] as String?;
        // A group choice belongs to a new download. If its state changed
        // while the sheet was open, leave the current task as it is.
        if ((group == null) != (presentation.download != null)) {
          throw StateError('The download state changed');
        }
        if (group?.isEmpty == true) throw ArgumentError.value(group, 'group');
        await logic.handleTapDownload(
          choose: () async =>
              group == null ? null : (group: group, downloadOriginalImage: userSetting.hasLoggedIn() && args['originalImages'] == true),
          openReader: openReader,
        );
      case GalleryDetailAction.favorite:
        if (!userSetting.hasLoggedIn()) throw StateError('Favorite requires login');
        final useDefault = args['useDefault'] == true && preferenceSetting.enableDefaultFavorite.isTrue;
        final choice = args['favoriteIndex'] as int?;
        if (choice != null && (choice < 0 || choice >= favoriteSetting.favoriteTagNames.length)) {
          throw ArgumentError.value(choice, 'favoriteIndex');
        }
        final remove = args['remove'] == true;
        if (remove && (choice == null || choice != presentation.favoriteIndex)) {
          throw StateError('The favorite category changed');
        }
        await logic.handleTapFavorite(
          useDefault: useDefault,
          choose: () async => choice == null
              ? null
              : (favIndex: choice, isDelete: remove, note: args['note'] as String? ?? '', remember: args['remember'] == true),
        );
        if (logic.state.favoriteState == LoadingState.error) {
          final deleting = remove || (useDefault && presentation.favoriteIndex != null && presentation.favoriteIndex == userSetting.defaultFavoriteIndex.value);
          message = deleting ? 'removeFavoriteFailed'.tr : 'favoriteGalleryFailed'.tr;
        }
      case GalleryDetailAction.rating:
        if (!userSetting.hasLoggedIn()) throw StateError('Rating requires login');
        final rating = (args['rating'] as num).toDouble();
        if (!rating.isFinite || rating < 0.5 || rating > 5 || (rating * 2) % 1 != 0) {
          throw ArgumentError.value(rating, 'rating');
        }
        await logic.handleTapRating(choose: () async => rating);
        if (logic.state.ratingState == LoadingState.error) message = 'ratingFailed'.tr;
      case GalleryDetailAction.archive:
        if (presentation.archiveStatus == null) return null;
        await logic.handleTapArchive(null, confirmReUnlock: () async => args['confirmed'] == true, openReader: openReader);
      default:
        return null;
    }
    if (!identical(_details[id], logic)) return null;
    if (preparedReader != null) _preparedReads[id] = preparedReader!;
    return {
      'detail': await _detailSnapshot(logic, compact: args['compact'] != false),
      'openReader': preparedReader != null,
      'error': message,
    };
  }

  static Future<Object?> _detailAuxiliary(String id, Map<String, Object?> args) async {
    final logic = _details[id];
    if (logic == null) return null;
    final state = logic.state;
    final gallery = state.galleryDetails;
    final url = state.galleryUrl;
    final gid = url.gid;
    final action = args['action'] as String;
    switch (action) {
      case 'history':
        return [
          if (gallery?.parentGalleryUrl case final parent?) {'title': parent.url, 'url': parent.url},
          for (final child in gallery?.childrenGalleries ?? [])
            {'title': child.title, 'url': child.galleryUrl.url, 'detail': child.updateTime},
        ];
      case 'jump':
        final page = args['page'] as int;
        if (gallery == null || page < 0 || page >= gallery.thumbnailsPageCount) return <Object>[];
        final thumbnails = await ehRequest.requestDetailPage(
          galleryUrl: url.url,
          thumbnailsPageIndex: page,
          parser: EHSpiderParser.detailPage2RangeAndThumbnails,
        );
        return [
          for (final (offset, item) in thumbnails.thumbnails.indexed)
            {
              'index': thumbnails.imageNoFrom + offset - 1,
              'url': item.thumbUrl,
              'crop': !item.isLarge && item.offSet != null && item.thumbWidth != null && item.thumbHeight != null
                  ? [item.offSet, item.thumbWidth, item.thumbHeight]
                  : null,
            },
        ];
      case 'jumpImage':
        return await _loadImage(GalleryImage(url: args['url'] as String));
      case 'torrent':
        final torrents = await ehRequest.requestTorrentPage(gid, url.token, EHSpiderParser.torrentPage2GalleryTorrent);
        return [
          for (final torrent in [...torrents.where((t) => !t.outdated), ...torrents.where((t) => t.outdated)])
            {
              'title': torrent.title,
              'detail': '${torrent.size} · ${torrent.seeds} ↑',
              'url': torrent.torrentUrl,
              'magnet': torrent.magnetUrl
            },
        ];
      case 'hh':
        if (!userSetting.hasLoggedIn() || gallery == null) return {'error': 'needLoginToOperate'.tr};
        final info = await ehRequest.get(url: gallery.archivePageUrl, parser: EHSpiderParser.archivePage2HHInfo);
        return [
          for (final archive in info.archives)
            if (archive.resolution != null)
              {'title': archive.resolutionDesc, 'detail': '${archive.size} · ${archive.cost}', 'id': archive.resolution},
        ];
      case 'sendHH':
        if (!userSetting.hasLoggedIn() || gallery == null) return {'error': 'needLoginToOperate'.tr};
        final message = await ehRequest.requestHHDownload(
          url: gallery.archivePageUrl,
          resolution: args['resolution'] as String,
          parser: EHSpiderParser.downloadHHPage2Result,
        );
        return {'message': message};
      case 'tag':
        final member = userSetting.ipbMemberId.value;
        if (!userSetting.hasLoggedIn() || member == null || state.apikey == null) {
          return {'error': 'needLoginToOperate'.tr};
        }
        final tag = (args['text'] as String).trim();
        if (tag.isEmpty) return null;
        final error = await ehRequest.voteTag(
          gid,
          url.token,
          member,
          state.apikey!,
          tag,
          true,
          parser: EHSpiderParser.voteTagResponse2ErrorMessage,
        );
        if (error?.isNotEmpty == true) return {'error': error};
        logic.removeCache();
        await logic.getDetails(useCacheIfAvailable: false);
      case 'delete':
        if (args['confirmed'] != true) return null;
        if (galleryDownloadService.containGallery(gid)) {
          await galleryDownloadService.deleteGalleryByGid(gid);
        } else if (archiveDownloadService.containArchive(gid)) {
          await archiveDownloadService.deleteArchive(gid);
        }
      case 'block':
        if (args['confirmed'] != true) return null;
        await logic.blockGallery();
      case 'reset':
        if (args['confirmed'] != true) return null;
        await logic.handleResetReadProgress();
      case 'commentLink':
        final uri = Uri.tryParse(args['url'] as String);
        if (uri == null || !['http', 'https'].contains(uri.scheme) || uri.host.isEmpty) return {'error': 'retry'.tr};
        if (uri.host == 'e-hentai.org' || uri.host == 'exhentai.org') {
          final canonical = 'https://${uri.host}${uri.path}';
          final target = GalleryUrl.tryParse(canonical);
          if (target != null) return {'galleryUrl': target.url};
          final image = GalleryImagePageUrl.tryParse(canonical);
          if (image != null) {
            await toRoute(Routes.imagePage, arguments: GalleryImagePageArgument(galleryImagePageUrl: image), offAllBefore: false);
            return null;
          }
        }
        if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) return {'error': 'retry'.tr};
        return null;
      case 'commentEdit' || 'commentAdd' || 'commentVote' || 'commentBlock':
        final commentId = args['comment'] as int?;
        final comment = gallery?.comments.firstWhereOrNull((entry) => entry.id == commentId);
        if (action == 'commentBlock') {
          if (comment?.username == null || args['confirmed'] != true || comment!.fromMe) return null;
          await logic.blockUser(comment);
        } else {
          if (!userSetting.hasLoggedIn() || gallery == null) return {'error': 'needLoginToOperate'.tr};
          if (action == 'commentVote') {
            final member = userSetting.ipbMemberId.value;
            if (comment == null ||
                comment.fromMe ||
                gallery.comments.any((entry) => entry.fromMe) ||
                member == null ||
                state.apikey == null) return null;
            final up = args['up'] == true;
            final score = await ehRequest.voteComment(
              gid,
              url.token,
              member,
              state.apikey!,
              comment.id,
              up,
              parser: EHSpiderParser.votingCommentResponse2Score,
            );
            if (score == null) return {'error': 'voteCommentFailed'.tr};
            logic.onCommentVoted(comment, up, score > 0 ? '+$score' : '$score');
          } else {
            if (action == 'commentEdit' && comment?.fromMe != true) return null;
            final value = (args['text'] as String).trim();
            if (value.length < 3) return {'error': 'commentTooShort'.tr};
            if (value.replaceAll(RegExp(r'\s'), '').toLowerCase().contains('jhentai')) {
              return {'error': 'noJHenTaiHints'.tr};
            }
            String? error;
            try {
              error = comment == null
                  ? await ehRequest.requestSendComment(galleryUrl: url.url, content: value, parser: EHSpiderParser.sendComment2ErrorMsg)
                  : await ehRequest.requestUpdateComment(
                      galleryUrl: url.url,
                      commentId: comment.id,
                      content: value,
                      parser: EHSpiderParser.sendComment2ErrorMsg,
                    );
            } on DioException catch (exception) {
              if (exception.response?.statusCode != 302) rethrow;
            }
            if (error != null) return {'error': error};
            await logic.getDetails(useCacheIfAvailable: false);
          }
        }
      default:
        return null;
    }
    if (!identical(_details[id], logic)) return null;
    return {'detail': await _detailSnapshot(logic, compact: args['compact'] != false)};
  }

  static GalleryImage? _image(String id, String source) {
    if (_lists.containsKey(id) || _homeShelves.containsKey(id)) {
      final gallery = _galleryInList(id, source);
      return gallery?.blockedByLocalRules == false ? gallery!.cover : null;
    }

    final logic = _details[id];
    if (logic == null) return null;
    final presentation = GalleryDetailPresentation(logic);
    if (source == 'cover') return presentation.cover;
    final index = source.startsWith('thumb:') ? int.tryParse(source.substring('thumb:'.length)) : null;
    return index == null ? null : presentation.thumbnail(index)?.image;
  }

  static Future<Uint8List?> _loadImage(GalleryImage? image) async {
    if (image == null) {
      return null;
    }
    final path = image.path;
    if (path != null && path.isNotEmpty) {
      final file = File(DownloadPathResolver.computeImageDownloadAbsolutePathFromRelativePath(path));
      if (await file.exists()) {
        return file.readAsBytes();
      }
    }
    final uri = Uri.tryParse(image.url);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      return null;
    }
    final url = uri.host == 's.exhentai.org' ? uri.replace(host: 'ehgt.org').toString() : uri.toString();
    return getNetworkImageData(url, useCache: true);
  }
}

enum _BrowseListCommand { start, refresh, next }

enum _BrowseSearchSource {
  home,
  ranklist,
  popular,
  favorite,
  watched,
  historyPage,
  text,
  tag,
  history,
  quickSearch,
  image;

  bool get recordsHistory => switch (this) {
        text || tag || history || quickSearch => true,
        _ => false,
      };
}

class _BrowseListRequest {
  const _BrowseListRequest(this.id, this.command, this.source, this.options);

  factory _BrowseListRequest.fromMessage(Map<String, Object?> message) {
    final command = _BrowseListCommand.values.byName(message['command'] as String);
    final source = _BrowseSearchSource.values.byName(message['source'] as String);
    return _BrowseListRequest(message['id'] as String, command, source, message);
  }

  final String id;
  final _BrowseListCommand command;
  final _BrowseSearchSource source;
  final Map<String, Object?> options;
  String? get keyword => options['keyword'] as String?;
  String? get presetName => options['presetName'] as String?;
}

/// Headless host inside [HomePage] that evaluates setting subpage widgets and
/// publishes their reactive [NativeMenuRows] directly to native UIKit pages.
class NativeBrowseSettingsHost extends StatelessWidget {
  const NativeBrowseSettingsHost({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<({String id, String route, Widget widget})>>(
      valueListenable: NativeBrowseService.nativeSettingSubpages,
      builder: (context, subpages, _) {
        if (subpages.isEmpty) return const SizedBox.shrink();
        return Offstage(
          offstage: true,
          child: Stack(
            children: [
              for (final entry in subpages)
                KeyedSubtree(
                  key: ValueKey(entry.id),
                  child: NativeSettingHostScope(
                    subpageId: entry.id,
                    publish: NativeBrowseService.publishSettingSubpage,
                    child: entry.widget,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
