import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:extended_image/extended_image.dart' show getNetworkImageData;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../config/ui_config.dart';
import '../consts/locale_consts.dart';
import '../model/gallery.dart';
import '../model/gallery_image.dart';
import '../model/gallery_tag.dart';
import '../pages/base/base_page_logic.dart';
import '../service/archive_download_service.dart';
import '../service/gallery_download/download_path_resolver.dart';
import '../service/gallery_download/gallery_download_service.dart';
import '../service/read_progress_service.dart';
import '../setting/preference_setting.dart';
import '../setting/style_setting.dart';
import '../utils/date_util.dart';
import '../utils/native_window_geometry.dart';
import 'adaptive_split_view.dart';
import 'content_swipe_back.dart';
import 'native_glass_rail.dart';
import 'native_window_scaffold.dart';

/// UIKit owns the scroll position and cells. The existing page logic still
/// supplies galleries, pagination and actions.
class NativeGalleryList extends StatefulWidget {
  const NativeGalleryList({super.key, required this.logic, required this.mode});

  final BasePageLogic logic;
  final ListMode mode;

  static bool isEnabled(BuildContext context) {
    final enabled = styleSetting.dashboardLiquidGlass.value;
    if (!enabled || kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return false;
    final geometry = NativeWindowGeometryScope.geometryOf(context);
    return geometry?.isDuoDevice == true && geometry?.supportsLiquidGlass == true;
  }

  @override
  State<NativeGalleryList> createState() => _NativeGalleryListState();
}

class _NativeGalleryListState extends State<NativeGalleryList> {
  static final _gestures = <Factory<OneSequenceGestureRecognizer>>{Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new)};
  MethodChannel? _channel;
  ValueNotifier<int>? _scrollEdge;
  Map<String, Gallery> _galleries = const {};
  Map<String, Object?> _data = const {};
  final _images = <String, Future<Uint8List?>>{};
  final _back = NativeSurfaceBackGesture();
  final _coverFlight = ValueNotifier<({String id, Gallery gallery, Rect frame, MemoryImage image})?>(null);
  bool _opening = false;
  late final void Function(bool) _moveToTop = (animated) {
    if (!animated) widget.logic.state.nativeGalleryOffset = 0;
    _channel?.invokeMethod<void>('top', animated);
  };

  void _bind(int id) {
    if (!mounted) return;
    _channel = MethodChannel('jhentai/gallery_list/$id')..setMethodCallHandler(_receive);
    widget.logic.state.moveNativeGalleryToTop = _moveToTop;
    _channel?.invokeMethod<void>('configure', _data);
  }

  Future<Object?> _receive(MethodCall call) async {
    if (!mounted) return null;
    switch (call.method) {
      case 'image':
        final gallery = _galleries[call.arguments];
        return gallery == null || gallery.blockedByLocalRules ? null : _loadImage(gallery.cover);
      case 'progress':
        final gallery = _galleries[call.arguments];
        final total = gallery?.pageCount ?? 0;
        if (gallery == null || total <= 0) return null;
        final index = await Get.find<ReadProgressService>().getReadProgress(gallery.gid);
        return index == 0 ? null : ((index + 1) / total).clamp(0.0, 1.0);
      case 'offset':
        widget.logic.state.nativeGalleryOffset = (call.arguments as num).toDouble();
      case 'titleEdge':
        _scrollEdge?.value = (call.arguments as num).toInt();
      case 'direction':
        widget.logic.updateScrollDirection(movingTowardTop: call.arguments == true);
      case 'backStart':
        if (_acceptsActions) _back.begin(context);
      case 'backUpdate':
        _back.update((call.arguments as num).toDouble());
      case 'backEnd':
        _back.end((call.arguments as num).toDouble());
      case 'drawer':
        if (!_acceptsActions) return null;
        final leading = call.arguments == 'start';
        if (leading && ModalRoute.canPopOf(context) == true) return null;
        final scaffold = _drawerScaffold(leading: leading);
        if (leading && preferenceSetting.enableLeftMenuDrawerGesture.value) scaffold?.openDrawer();
        if (!leading && preferenceSetting.enableQuickSearchDrawerGesture.value) scaffold?.openEndDrawer();
      case 'loadMore':
        if (_acceptsActions) await widget.logic.loadMore();
      case 'refresh':
        if (_acceptsActions) await widget.logic.handlePullDown();
      case 'open':
      case 'menu':
        if (!_acceptsActions) return null;
        final data = call.arguments as List;
        final id = data[0] as String;
        final gallery = _galleries[id];
        if (gallery == null) return null;
        final frame =
            Rect.fromLTWH((data[1] as num).toDouble(), (data[2] as num).toDouble(), (data[3] as num).toDouble(), (data[4] as num).toDouble());
        if (call.method == 'open') {
          final bytes = data.length > 5 ? data[5] as Uint8List? : null;
          _open(id, gallery, frame, bytes);
        } else {
          final box = context.findRenderObject();
          if (box is RenderBox) widget.logic.handleLongPressCard(context, gallery, position: box.localToGlobal(frame.center));
        }
    }
    return null;
  }

  bool get _acceptsActions => nativeRailPageIsVisible(this) && NativeRailScope.of(context)?.covered != true;

  ScaffoldState? _drawerScaffold({required bool leading}) {
    ScaffoldState? owner;
    context.visitAncestorElements((element) {
      if (element is StatefulElement && element.state is ScaffoldState) {
        final scaffold = element.state as ScaffoldState;
        if (leading ? scaffold.hasDrawer : scaffold.hasEndDrawer) {
          owner = scaffold;
          return false;
        }
      }
      return true;
    });
    return owner;
  }

  Future<void> _open(String id, Gallery gallery, Rect frame, Uint8List? bytes) async {
    if (_opening) return;
    final compact = AdaptiveSplitView.compactOf(context) ?? styleSetting.isInMobileLayout;
    if (!compact || gallery.blockedByLocalRules || frame.isEmpty || bytes == null) {
      _coverFlight.value = null;
      widget.logic.handleTapGalleryCard(gallery, coverPreview: bytes);
      return;
    }
    final image = MemoryImage(bytes);
    _opening = true;
    // Keep the source cover visible until Flutter can draw the already-decoded preview.
    var ready = true;
    await precacheImage(image, context, onError: (_, __) => ready = false).timeout(
      const Duration(milliseconds: 42),
      onTimeout: () {
        ready = false;
      },
    );
    if (!mounted) return;
    if (!_acceptsActions || !ready) {
      _opening = false;
      _coverFlight.value = null;
      if (_acceptsActions) widget.logic.handleTapGalleryCard(gallery, coverPreview: bytes);
      return;
    }
    _coverFlight.value = (id: id, gallery: gallery, frame: frame, image: image);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _opening = false;
      if (_acceptsActions) widget.logic.handleTapGalleryCard(gallery, coverPreview: bytes);
    });
  }

  Future<Uint8List?> _loadImage(GalleryImage image) async {
    final path = image.path;
    if (path != null && path.isNotEmpty) {
      final file = File(DownloadPathResolver.computeImageDownloadAbsolutePathFromRelativePath(path));
      if (await file.exists()) return file.readAsBytes();
    }
    final uri = Uri.tryParse(image.url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return null;
    final url = uri.host == 's.exhentai.org' ? uri.replace(host: 'ehgt.org').toString() : image.url;
    final request = _images.putIfAbsent(url, () => getNetworkImageData(url, useCache: true));
    try {
      return await request;
    } finally {
      if (identical(_images[url], request)) _images.remove(url);
    }
  }

  String _displayDate(Gallery gallery) {
    if (preferenceSetting.showUtcTime.value || gallery.publishTime.isEmpty) {
      return gallery.publishTime;
    }
    try {
      return DateUtil.transformUtc2LocalTimeString(gallery.publishTime);
    } on FormatException {
      return gallery.publishTime;
    }
  }

  @override
  void dispose() {
    final state = widget.logic.state;
    if (identical(state.moveNativeGalleryToTop, _moveToTop)) state.moveNativeGalleryToTop = null;
    _back.dispose();
    _coverFlight.dispose();
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _scrollEdge = NativeHeaderInset.scrollEdgeOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = widget.logic.state;
    final mode = widget.mode;
    final grid = mode.name.startsWith('waterfallFlow');
    final tags = mode == ListMode.listWithTags || mode == ListMode.flat;
    final big = mode == ListMode.waterfallFlowBig;
    final flat = mode == ListMode.flat || mode == ListMode.flatWithoutTags;
    final geometry = NativeWindowGeometryScope.geometryOf(context);
    final railInset = geometry?.glassRailContentInset ?? 0.0;
    final media = MediaQuery.of(context);
    final seen = <String, int>{};
    final galleries = <String, Gallery>{};
    final entries = <Map<String, Object?>>[];
    for (final gallery in state.galleries) {
      final url = gallery.galleryUrl.url;
      final occurrence = seen.update(url, (count) => count + 1, ifAbsent: () => 0);
      final id = '$url#$occurrence';
      galleries[id] = gallery;
      final width = gallery.cover.width ?? 0;
      final height = gallery.cover.height ?? 0;
      final allTags = gallery.tags.values.expand((list) => list);
      final orderedTags = grid
          ? allTags
          : [
              ...allTags.where((tag) => tag.backgroundColor != null),
              ...allTags.where((tag) => tag.backgroundColor == null),
            ];
      entries.add({
        'id': id,
        'title': gallery.title,
        'uploader': gallery.uploader,
        'cover': gallery.blockedByLocalRules ? null : gallery.cover.path ?? gallery.cover.url,
        'ratio': height > 0 && width > 0 ? height / width : 4 / 3,
        'category': gallery.category,
        'categoryColor': UIConfig.galleryCategoryColor[gallery.category]?.toARGB32(),
        'language': LocaleConsts.language2Abbreviation[gallery.language],
        'pages': gallery.pageCount == null ? null : '${gallery.pageCount}P',
        'rating': gallery.rating,
        'rated': gallery.hasRated,
        'time': grid ? null : _displayDate(gallery),
        'expunged': gallery.isExpunged,
        'tags': [
          if (tags || big)
            for (final tag in orderedTags)
              {
                'title': (tag.tagData.tagName ?? tag.tagData.key) +
                    (grid
                        ? ''
                        : switch (tag.voteStatus) {
                            EHTagVoteStatus.up => '↑',
                            EHTagVoteStatus.down => '↓',
                            _ => '',
                          }),
                'ink': tag.color?.toARGB32(),
                'fill': tag.backgroundColor?.toARGB32(),
              },
        ],
        'favoriteColor': gallery.isFavorite ? UIConfig.favoriteTagColor[gallery.favoriteTagIndex!].toARGB32() : null,
        'downloaded': galleryDownloadService.containGallery(gallery.gid) || archiveDownloadService.containArchive(gallery.gid),
        'blocked': gallery.blockedByLocalRules,
      });
    }
    _galleries = galleries;
    final data = <String, Object?>{
      'cards': entries,
      'dark': theme.brightness == Brightness.dark,
      'background': UIConfig.backGroundColor(context).toARGB32(),
      'surface': (theme.cardTheme.color ?? scheme.surfaceContainerLow).toARGB32(),
      'foreground': scheme.onSurface.toARGB32(),
      'secondary': UIConfig.galleryCardTextColor(context).toARGB32(),
      'accent': scheme.primary.toARGB32(),
      'divider': theme.dividerColor.toARGB32(),
      'coverFill': (grid ? UIConfig.waterFallFlowCardBackGroundColor(context) : UIConfig.galleryCardBackGroundColor(context)).toARGB32(),
      'shadow': UIConfig.galleryCardShadowColor(context).toARGB32(),
      'tagFill': UIConfig.ehTagBackGroundColor(context).toARGB32(),
      'tagInk': UIConfig.ehTagTextColor(context).toARGB32(),
      'star': UIConfig.galleryRatingStarColor.toARGB32(),
      'ratedStar': UIConfig.galleryRatingStarRatedColor(context).toARGB32(),
      'emptyStar': UIConfig.galleryRatingStarUnRatedColor(context).toARGB32(),
      'starIcons': [nativeIcon(Icons.star), nativeIcon(Icons.star_half), nativeIcon(Icons.star_border)],
      'filtered': 'filtered'.tr,
      'top': NativeHeaderInset.paddingOf(context).top,
      'bottom': media.padding.bottom,
      'right': NativeWindowPane.isTrailing(context) ? (railInset > 0 ? railInset : media.padding.right) : 0,
      'visual': mode.name,
      'titleSize': media.textScaler.scale(grid ? UIConfig.waterFallFlowCardTitleSize : UIConfig.galleryCardTitleSize),
      'bodySize': media.textScaler.scale(grid ? 9 : UIConfig.galleryCardTextSize),
      'categorySize': media.textScaler.scale(grid ? 8 : 15),
      'tagSize': media.textScaler.scale(grid ? UIConfig.waterFallFlowCardTagTextSize : 12),
      'gridMaxCoverHeight': big ? UIConfig.waterFallFlowCardMaxHeightBig : UIConfig.waterFallFlowCardMaxHeightSmall,
      'grid': grid,
      'columns': grid ? styleSetting.crossAxisCountInWaterFallFlow.value : null,
      'columnWidth': mode == ListMode.waterfallFlowBig ? UIConfig.waterFallFlowCardWidthBig : UIConfig.waterFallFlowCardWidthSmall,
      'cardHeight': tags ? UIConfig.galleryCardHeight : UIConfig.galleryCardHeightWithoutTags,
      'coverWidth': tags ? UIConfig.galleryCardCoverWidth : UIConfig.galleryCardCoverWidthWithoutTags,
      'coverRight': styleSetting.moveCover2RightSide.value,
      'flat': flat,
      'loading': state.loadingState.name,
      'refreshing': state.refreshState.name == 'loading',
      'emptyLabel': 'noData'.tr,
      'retryLabel': 'retry'.tr,
      'swipe': preferenceSetting.enableSwipeBackGesture.value && ModalRoute.canPopOf(context) == true,
      'startDrawer':
          preferenceSetting.enableLeftMenuDrawerGesture.value && ModalRoute.canPopOf(context) != true && _drawerScaffold(leading: true) != null,
      'endDrawer': preferenceSetting.enableQuickSearchDrawerGesture.value && _drawerScaffold(leading: false) != null,
      'drawerEdgeWidth': preferenceSetting.drawerGestureEdgeWidth.value,
    };
    if (!const DeepCollectionEquality().equals(data, _data)) {
      _data = data;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(data, _data)) _channel?.invokeMethod<void>('configure', data);
      });
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: UIConfig.backGroundColor(context)),
        ContentSwipeBackExclusion(
          child: UiKitView(
            viewType: 'jhentai/gallery_list',
            creationParams: {...data, 'offset': state.nativeGalleryOffset},
            creationParamsCodec: const StandardMessageCodec(),
            gestureRecognizers: _gestures,
            onPlatformViewCreated: _bind,
          ),
        ),
        ValueListenableBuilder(
          valueListenable: _coverFlight,
          builder: (context, hero, _) {
            if (hero == null || !(AdaptiveSplitView.compactOf(context) ?? styleSetting.isInMobileLayout)) {
              return const SizedBox.shrink();
            }
            return Positioned.fromRect(
              rect: hero.frame,
              child: IgnorePointer(
                child: Hero(
                  tag: hero.gallery.cover,
                  transitionOnUserGestures: true,
                  placeholderBuilder: (_, size, __) => NativeCoverFlightPlaceholder(
                    size: size,
                    onFlight: (active) => _channel?.invokeMethod<void>('heroCover', active ? hero.id : null),
                  ),
                  flightShuttleBuilder: (_, __, ___, ____, _____) => Image(image: hero.image, fit: BoxFit.contain),
                  child: const SizedBox.expand(),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// The Flutter Hero becomes the only painted cover while its native cell stays mounted.
class NativeCoverFlightPlaceholder extends StatefulWidget {
  const NativeCoverFlightPlaceholder({super.key, required this.size, required this.onFlight});

  final Size size;
  final ValueChanged<bool> onFlight;

  @override
  State<NativeCoverFlightPlaceholder> createState() => _NativeCoverFlightPlaceholderState();
}

class _NativeCoverFlightPlaceholderState extends State<NativeCoverFlightPlaceholder> {
  @override
  void initState() {
    super.initState();
    widget.onFlight(true);
  }

  @override
  void dispose() {
    widget.onFlight(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(size: widget.size);
}
