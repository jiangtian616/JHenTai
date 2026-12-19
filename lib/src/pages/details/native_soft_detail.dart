part of 'details_page.dart';

/// Keeps the gallery data and actions in Dart while the iOS viewport scrolls
/// actual UIKit cells and applies its system edge effect to the header.
class _NativeSoftDetail extends StatelessWidget {
  const _NativeSoftDetail({required this.page, required this.useRail, required this.menu});
  final DetailsPage page;
  final bool useRail;
  final List<_DetailMenuAction> menu;

  DetailsPageLogic get logic => page.logic;
  DetailsPageState get state => page.state;

  @override
  Widget build(BuildContext context) => AdaptivePaneRouteVisibility(child: Scaffold(body: _watchUpdates()));

  Widget _watchUpdates() {
    const ids = [
      DetailsPageLogic.detailsId,
      DetailsPageLogic.loadingStateId,
      DetailsPageLogic.thumbnailsId,
      DetailsPageLogic.loadingThumbnailsStateId,
      DetailsPageLogic.favoriteId,
      DetailsPageLogic.ratingId,
    ];
    Widget watch(int index, int readIndex) => index == ids.length
        ? GetBuilder<GalleryDownloadService>(
            id: '${galleryDownloadService.galleryDownloadProgressId}::${state.galleryUrl.gid}',
            builder: (_) => GetBuilder<ArchiveDownloadService>(
              id: '${ArchiveDownloadService.archiveStatusId}::${state.galleryUrl.gid}',
              builder: (_) => Builder(builder: (context) => Obx(() => _buildViewport(context, readIndex))),
            ),
          )
        : GetBuilder<DetailsPageLogic>(global: false, init: logic, id: ids[index], builder: (_) => watch(index + 1, readIndex));
    return GetBuilder<DetailsPageLogic>(
      global: false,
      init: logic,
      id: DetailsPageLogic.readButtonId,
      builder: (_) => FutureBuilder<int>(
        future: logic.getReadIndexRecord(),
        builder: (_, snapshot) => watch(0, snapshot.data ?? 0),
      ),
    );
  }

  Widget _buildViewport(BuildContext context, int readIndex) {
    final presentation = GalleryDetailPresentation(logic, readIndex: readIndex);
    final content = NativeDetailContent(presentation, compact: styleSetting.isInMobileLayout);
    final detail = state.galleryDetails;
    final cover = presentation.cover;
    final scheme = Theme.of(context).colorScheme;
    final geometry = NativeWindowGeometryScope.geometryOf(context);
    final trailing = NativeWindowPane.isTrailing(context);
    final inline = geometry?.hasInlineHeader == true;
    final pageTop = geometry?.rightRail != null ? geometry!.pageTopInset : MediaQuery.paddingOf(context).top;
    final railInset = page._detailRailWidth(context);
    final headerRight = inline && trailing ? geometry!.headerTrailingWidth : railInset;
    final headerHeight = inline ? geometry!.headerHeight + 7 : pageTop + kToolbarHeight;
    final headerStart = inline ? geometry!.headerTopInset + 7 : pageTop;
    final actions = <String, VoidCallback>{
      'back': () => backRoute(currentRoute: Routes.details),
      'refresh': logic.handleRefresh,
      if (cover != null) 'cover': () => toRoute(Routes.singleImagePage, arguments: cover),
      if (detail != null) ...{
        'metadata': () => Get.dialog(EHGalleryDetailDialog(galleryDetail: detail)),
        'comments': () => toRoute(Routes.comment, arguments: detail.comments),
        'nextThumbnails': logic.loadMoreThumbnails,
      },
      if (detail?.newVersionGalleryUrl case final newer?)
        'newVersion': () => toRoute(Routes.details, arguments: DetailsPageArgument(galleryUrl: newer), preventDuplicates: false),
      for (final entry in content.searches.entries) entry.key: () => newSearch(keyword: entry.value, forceNewRoute: true),
      for (final entry in content.tags.entries) 'hold:${entry.key}': () => logic.showTagDialog(entry.value),
      for (var index = 0; index < (detail?.thumbnails.length ?? 0); index++) 'thumb:$index': () => logic.goToReadPage(index),
      for (final entry in menu) 'menu:${entry.native.id}': entry.native.onPressed,
    };
    for (final action in GalleryDetailAction.values) {
      final control = presentation.control(action);
      if (!control.enabled) continue;
      actions[action.name] = () {
        switch (action) {
          case GalleryDetailAction.read:
            logic.goToReadPage();
          case GalleryDetailAction.download:
            logic.handleTapDownload();
          case GalleryDetailAction.favorite:
            logic.handleTapFavorite(useDefault: preferenceSetting.enableDefaultFavorite.isTrue);
          case GalleryDetailAction.rating:
            logic.handleTapRating();
          case GalleryDetailAction.archive:
            logic.handleTapArchive(context);
          case GalleryDetailAction.hh:
            logic.handleTapHH();
          case GalleryDetailAction.similar:
            logic.searchSimilar();
          case GalleryDetailAction.torrent:
            logic.handleTapTorrent();
        }
      };
      if (control.longPress) {
        if (action == GalleryDetailAction.favorite) {
          actions['hold:${action.name}'] = () => logic.handleTapFavorite(useDefault: false);
        } else {
          actions['hold:${action.name}'] = () => toRoute(Routes.download);
        }
      }
    }
    final material = MaterialLocalizations.of(context);
    final data = <String, Object?>{
      ...content.packet,
      'dark': scheme.brightness == Brightness.dark,
      'background': scheme.surface.toARGB32(),
      'surface': scheme.surfaceContainerHigh.toARGB32(),
      'foreground': scheme.onSurface.toARGB32(),
      'secondary': scheme.onSurfaceVariant.toARGB32(),
      'accent': scheme.primary.toARGB32(),
      'divider': Theme.of(context).dividerColor.toARGB32(),
      'height': headerHeight,
      'headerStart': headerStart,
      'headerRight': headerRight,
      'bodyRight': railInset,
      'bodyBottom': geometry?.safeArea.bottom ?? MediaQuery.paddingOf(context).bottom,
      'commentBackground': (Theme.of(context).cardTheme.color ?? scheme.surfaceContainerLow).toARGB32(),
      'localHeader': !useRail,
      'swipeBack': preferenceSetting.enableSwipeBackGesture.value && ModalRoute.of(context)?.canPop == true,
      'backLabel': material.backButtonTooltip,
      'leadingIcon': nativeIcon(Icons.arrow_back_ios_new),
      'moreLabel': material.moreButtonTooltip,
      'moreIcon': nativeIcon(Icons.more_horiz),
      'menu': [
        for (final entry in menu)
          {
            'id': 'menu:${entry.native.id}',
            'title': entry.native.label,
            'symbol': entry.native.symbol,
            'icon': nativeIcon(entry.icon),
            'destructive': entry.native.destructive,
          },
      ],
    };
    return _NativeSoftDetailViewport(
      data: data,
      images: content.images,
      actions: actions,
      useRail: useRail,
      heroTag: state.gallery?.cover ?? cover,
      coverPreview: state.coverPreview,
    );
  }
}

class _NativeSoftDetailViewport extends StatefulWidget {
  const _NativeSoftDetailViewport({
    required this.data,
    required this.images,
    required this.actions,
    required this.useRail,
    required this.heroTag,
    required this.coverPreview,
  });

  final Map<String, Object?> data;
  final Map<String, GalleryImage> images;
  final Map<String, VoidCallback> actions;
  final bool useRail;
  final GalleryImage? heroTag;
  final Uint8List? coverPreview;

  @override
  State<_NativeSoftDetailViewport> createState() => _NativeSoftDetailViewportState();
}

class _NativeSoftDetailViewportState extends State<_NativeSoftDetailViewport> {
  MethodChannel? _channel;
  bool _coverReady = false;
  bool _coverInFlight = false;
  bool _pastReturnThreshold = false;
  bool _movingTowardTop = false;
  CupertinoBackGestureController<dynamic>? _backGesture;
  GetPageRoute<dynamic>? _backRoute;
  final _coverScroll = ValueNotifier<double>(0);
  final _imageLoads = <String, Future<Uint8List?>>{};
  static final _gestures = <Factory<OneSequenceGestureRecognizer>>{
    Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
  };

  void _startBack() {
    final route = ModalRoute.of(context);
    if (_backGesture != null ||
        !nativeRailPageIsVisible(this) ||
        NativeRailScope.of(context)?.covered == true ||
        route is! GetPageRoute ||
        route.popGesture == false ||
        !route.popGestureEnabled ||
        route.popDisposition != RoutePopDisposition.pop) {
      return;
    }
    // ignore: invalid_use_of_protected_member
    final animation = route.controller;
    final navigator = route.navigator;
    if (animation != null && navigator != null) {
      _backRoute = route;
      _backGesture = CupertinoBackGestureController(navigator: navigator, controller: animation);
    }
  }

  void _finishBack(double velocity) {
    final gesture = _backGesture;
    final route = _backRoute;
    _backGesture = null;
    _backRoute = null;
    if (gesture == null || !gesture.navigator.mounted) return;
    if (route?.isCurrent == true) {
      gesture.dragEnd(velocity);
    } else {
      gesture.navigator.didStopUserGesture();
    }
  }

  @override
  void didUpdateWidget(covariant _NativeSoftDetailViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!const DeepCollectionEquality().equals(oldWidget.data, widget.data)) {
      _channel?.invokeMethod<void>('configure', widget.data);
    }
  }

  Future<Uint8List?> _loadImage(GalleryImage image) async {
    final path = image.path;
    if (path != null && path.isNotEmpty) {
      final file = File(DownloadPathResolver.computeImageDownloadAbsolutePathFromRelativePath(path));
      if (await file.exists()) return file.readAsBytes();
    }
    final uri = Uri.tryParse(image.url);
    if (uri == null || !{'http', 'https'}.contains(uri.scheme)) return null;
    final url = uri.host == 's.exhentai.org' ? uri.replace(host: 'ehgt.org').toString() : image.url;
    final future = _imageLoads.putIfAbsent(url, () => getNetworkImageData(url, useCache: true));
    try {
      return await future;
    } finally {
      if (identical(_imageLoads[url], future)) _imageLoads.remove(url);
    }
  }

  void _bind(int id) {
    if (!mounted) return;
    _channel = MethodChannel('jhentai/soft_detail/$id')
      ..setMethodCallHandler((call) async {
        if (!mounted) return null;
        switch (call.method) {
          case 'image':
            final image = widget.images[call.arguments];
            return image == null ? null : _loadImage(image);
          case 'scroll':
            final packet = call.arguments as List;
            _coverScroll.value = (packet[0] as num).toDouble();
            final pastThreshold = packet[1] == true;
            final movingTowardTop = packet.length > 2 && packet[2] == true;
            if (pastThreshold != _pastReturnThreshold || movingTowardTop != _movingTowardTop) {
              setState(() {
                _pastReturnThreshold = pastThreshold;
                _movingTowardTop = movingTowardTop;
              });
            }
          case 'coverReady':
            if (!_coverReady) setState(() => _coverReady = true);
          case 'backStart':
            _startBack();
          case 'backUpdate':
            _backGesture?.dragUpdate((call.arguments as num).toDouble());
          case 'backEnd':
            _finishBack((call.arguments as num).toDouble());
          case 'action':
            if (nativeRailPageIsVisible(this) && NativeRailScope.of(context)?.covered != true) {
              widget.actions[call.arguments]?.call();
            }
        }
        return null;
      });
    _channel?.invokeMethod<void>('configure', widget.data);
    if (_coverInFlight) _channel?.invokeMethod<void>('heroCover', true);
  }

  void _setCoverFlight(bool active) {
    _coverInFlight = active;
    _channel?.invokeMethod<void>('heroCover', active);
  }

  void _scrollToTop() => _channel?.invokeMethod<void>('scrollToTop');

  @override
  void dispose() {
    final navigator = _backGesture?.navigator;
    _backGesture = null;
    _backRoute = null;
    if (navigator != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (navigator.mounted) navigator.didStopUserGesture();
      });
    }
    _channel?.setMethodCallHandler(null);
    _coverScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cover = widget.images['cover'];
    final preview = widget.coverPreview;
    final compact = AdaptiveSplitView.compactOf(context) ?? styleSetting.isInMobileLayout;
    final background = Color(widget.data['background'] as int);
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: background),
        ContentSwipeBackExclusion(
          child: UiKitView(
            viewType: 'jhentai/soft_detail',
            creationParams: {...widget.data, if (preview != null) 'coverPreview': preview},
            creationParamsCodec: const StandardMessageCodec(),
            onPlatformViewCreated: _bind,
            gestureRecognizers: _gestures,
          ),
        ),
        if (compact && cover != null)
          ValueListenableBuilder<double>(
            valueListenable: _coverScroll,
            builder: (context, offset, _) {
              final top = (widget.data['height'] as num).toDouble() + 10 - offset;
              if (top < 0) return const SizedBox.shrink();
              return Positioned(
                left: 16,
                top: top,
                width: (widget.data['coverWidth'] as num).toDouble(),
                height: (widget.data['coverHeight'] as num).toDouble(),
                child: IgnorePointer(
                  child: Hero(
                    tag: widget.heroTag ?? cover,
                    transitionOnUserGestures: true,
                    placeholderBuilder: (_, size, __) => NativeCoverFlightPlaceholder(size: size, onFlight: _setCoverFlight),
                    child: _coverReady
                        ? const SizedBox.expand()
                        : preview != null
                            ? ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.memory(preview, fit: BoxFit.contain, alignment: Alignment.topCenter),
                              )
                            : EHImage(
                                galleryImage: cover,
                                borderRadius: BorderRadius.circular(8),
                                alignment: Alignment.topCenter,
                                loadingWidgetBuilder: () => const SizedBox.expand(),
                                loadingProgressWidgetBuilder: (_) => const SizedBox.expand(),
                                failedWidgetBuilder: (_) => const SizedBox.expand(),
                              ),
                    flightShuttleBuilder: (context, animation, direction, from, to) {
                      final source = from.widget as Hero;
                      final shuttle = direction == HeroFlightDirection.push ? source.flightShuttleBuilder : null;
                      if (shuttle != null) return shuttle(context, animation, direction, from, to);
                      return EHImage(galleryImage: cover, borderRadius: BorderRadius.circular(8), alignment: Alignment.topCenter);
                    },
                  ),
                ),
              );
            },
          ),
        Positioned(
          right: 16,
          bottom: 16 + MediaQuery.paddingOf(context).bottom,
          child: Obx(() {
            final permitted = scrollToTopPrefersVisible(movingTowardTop: _movingTowardTop);
            final visible = _pastReturnThreshold && permitted;
            return NativeWindowScrollToTop(
              visible: visible,
              onPressed: _scrollToTop,
              child: visible && !widget.useRail
                  ? FloatingActionButton(heroTag: null, onPressed: _scrollToTop, child: const Icon(Icons.arrow_upward))
                  : const SizedBox.shrink(),
            );
          }),
        ),
      ],
    );
  }
}
