import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/enum/config_enum.dart';
import 'package:jhentai/src/extension/widget_extension.dart';
import 'package:jhentai/src/pages/download/grid/local/local_gallery_grid_page.dart';
import 'package:jhentai/src/service/local_config_service.dart';
import 'package:jhentai/src/setting/preference_setting.dart';
import 'package:simple_animations/animation_controller_extension/animation_controller_extension.dart';
import 'package:simple_animations/animation_mixin/animation_mixin.dart';
import '../../config/ui_config.dart';
import '../../service/native_browse_service.dart';
import '../../routes/routes.dart';
import '../../utils/native_window_geometry.dart';
import '../../widget/native_glass_rail.dart';
import '../../widget/native_section_header.dart';
import '../../widget/native_window_scaffold.dart';
import 'grid/archive/archive_grid_download_page.dart';
import 'grid/gallery/gallery_grid_download_page.dart';
import 'list/archive/archive_list_download_page.dart';
import 'list/gallery/gallery_list_download_page.dart';
import 'list/gallery/gallery_list_download_page_logic.dart';
import 'list/local/local_gallery_list_page.dart';

bool get downloadPageImpliesBack => !NativeBrowseService.isActive;

/// A hosted download page has its search action in the native rail.
bool downloadPageUsesNativeSearch(BuildContext context) {
  final geometry = NativeWindowGeometryScope.geometryOf(context);
  return NativeSectionHeader.centerOf(context) != null &&
      geometry?.supportsSystemRail == true &&
      geometry?.horizontalBars == false;
}

class DownloadPage extends StatefulWidget {
  const DownloadPage({Key? key}) : super(key: key);

  static Future<void>? _warmUpFuture;

  /// Preload download body layout preference and gallery display groups before
  /// the user opens the Download section so the first frame paints immediately.
  static Future<void> warmUp() {
    return _warmUpFuture ??= () async {
      if (_DownloadPageState._cachedBodyType == null) {
        final bodyTypeString = await localConfigService.read(configKey: ConfigEnum.downloadPageBodyType);
        if (bodyTypeString != null) {
          final index = int.tryParse(bodyTypeString) ?? 0;
          if (index >= 0 && index < DownloadPageBodyType.values.length) {
            _DownloadPageState._cachedBodyType = DownloadPageBodyType.values[index];
          }
        }
      }
      if (!Get.isRegistered<GalleryListDownloadPageLogic>()) {
        Get.put<GalleryListDownloadPageLogic>(GalleryListDownloadPageLogic(), permanent: true);
      }
    }();
  }

  @override
  State<DownloadPage> createState() => _DownloadPageState();
}

class _DownloadPageState extends State<DownloadPage> {
  static DownloadPageBodyType? _cachedBodyType;
  DownloadPageGalleryType galleryType = preferenceSetting.defaultDownloadTab.value;
  late DownloadPageBodyType bodyType =
      _cachedBodyType ?? (GetPlatform.isMobile ? DownloadPageBodyType.list : DownloadPageBodyType.grid);

  @override
  void initState() {
    super.initState();

    if (_cachedBodyType == null) {
      localConfigService.read(configKey: ConfigEnum.downloadPageBodyType).then((bodyTypeString) {
        if (bodyTypeString != null) {
          final loaded = DownloadPageBodyType.values[int.tryParse(bodyTypeString) ?? 0];
          _cachedBodyType = loaded;
          if (mounted && loaded != bodyType) {
            setState(() => bodyType = loaded);
          }
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      child: NotificationListener<DownloadPageBodyTypeChangeNotification>(
        onNotification: (DownloadPageBodyTypeChangeNotification notification) {
          setState(() {
            galleryType = notification.galleryType ?? galleryType;
            bodyType = notification.bodyType ?? bodyType;
            _cachedBodyType = bodyType;
          });
          localConfigService.write(configKey: ConfigEnum.downloadPageBodyType, value: (notification.bodyType ?? bodyType).index.toString());
          return true;
        },
        child: NativeGlassRail(
          section: 'download/${galleryType.name}',
          buttons: [
            if (downloadPageUsesNativeSearch(context))
              GlassRailButton('downloadSearch', 'magnifyingglass', 'search'.tr, () => Get.toNamed(Routes.downloadSearch), icon: Icons.search),
          ],
          builder: (_, __) => switch ((galleryType, bodyType)) {
            (DownloadPageGalleryType.download, DownloadPageBodyType.list) =>
              GalleryListDownloadPage(key: const PageStorageKey('GalleryListDownloadBody')),
            (DownloadPageGalleryType.download, DownloadPageBodyType.grid) =>
              GalleryGridDownloadPage(key: const PageStorageKey('GalleryGridDownloadBody')),
            (DownloadPageGalleryType.archive, DownloadPageBodyType.list) =>
              ArchiveListDownloadPage(key: const PageStorageKey('ArchiveListDownloadBody')),
            (DownloadPageGalleryType.archive, DownloadPageBodyType.grid) =>
              ArchiveGridDownloadPage(key: const PageStorageKey('ArchiveGridDownloadBody')),
            (DownloadPageGalleryType.local, DownloadPageBodyType.list) =>
              LocalGalleryListPage(key: const PageStorageKey('LocalGalleryListBody')),
            (DownloadPageGalleryType.local, DownloadPageBodyType.grid) =>
              LocalGalleryGridPage(key: const PageStorageKey('LocalGalleryGridBody')),
          },
        ),
      ),
    ).enableMouseDrag();
  }
}

enum DownloadPageGalleryType { download, archive, local }

enum DownloadPageBodyType { list, grid }

class DownloadPageBodyTypeChangeNotification extends Notification {
  DownloadPageGalleryType? galleryType;
  DownloadPageBodyType? bodyType;

  DownloadPageBodyTypeChangeNotification({this.galleryType, this.bodyType});
}

class DownloadPageSegmentControl extends StatelessWidget {
  final DownloadPageGalleryType galleryType;

  const DownloadPageSegmentControl({Key? key, required this.galleryType}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final hosted = NativeSectionHeader.centerOf(context) != null;
    return NativeToolbarControl(
      id: 'downloadSection',
      button: GlassRailButton('downloadSection', 'square.stack.fill', galleryType.name.tr, () {}, menu: [
        for (final type in DownloadPageGalleryType.values)
          GlassRailMenuAction(type.name, type.name.tr, '', () {
            DownloadPageBodyTypeChangeNotification(galleryType: type).dispatch(context);
          }, selected: type == galleryType),
      ]),
      railChild: SizedBox(
        width: double.infinity,
        child: Padding(
          padding: EdgeInsetsDirectional.only(start: 16, top: hosted ? 0 : 22),
          child: Text(
            galleryType.name.tr,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.start,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      ),
      child: _buildSegmentedControl(context),
    );
  }

  Widget _buildSegmentedControl(BuildContext context) {
    // The offstage download tab is laid out during startup. An AppBar may
    // temporarily leave less space than the segmented control's own padding.
    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth < 12) {
        return const SizedBox.shrink();
      }
      return CupertinoSlidingSegmentedControl<DownloadPageGalleryType>(
        groupValue: galleryType,
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 3),
        children: {
          DownloadPageGalleryType.download: SizedBox(
            width: UIConfig.downloadPageSegmentedControlWidth,
            child: Center(
              child: Text(
                'download'.tr,
                style: const TextStyle(fontSize: UIConfig.downloadPageSegmentedTextSize, fontWeight: FontWeight.bold),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          DownloadPageGalleryType.archive: Text(
            'archive'.tr,
            style: const TextStyle(fontSize: UIConfig.downloadPageSegmentedTextSize, fontWeight: FontWeight.bold),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          DownloadPageGalleryType.local: Text(
            'local'.tr,
            style: const TextStyle(fontSize: UIConfig.downloadPageSegmentedTextSize, fontWeight: FontWeight.bold),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        },
        onValueChanged: (value) => DownloadPageBodyTypeChangeNotification(galleryType: value!).dispatch(context),
      );
    });
  }
}

class GroupOpenIndicator extends StatefulWidget {
  final bool isOpen;

  const GroupOpenIndicator({Key? key, required this.isOpen}) : super(key: key);

  @override
  State<GroupOpenIndicator> createState() => _GroupOpenIndicatorState();
}

class _GroupOpenIndicatorState extends State<GroupOpenIndicator> with AnimationMixin {
  bool isOpen = false;
  late Animation<double> animation = Tween<double>(begin: 0.0, end: -0.25).animate(controller);

  @override
  void initState() {
    super.initState();

    isOpen = widget.isOpen;
    if (isOpen) {
      controller.forward(from: 1);
    }
  }

  @override
  void didUpdateWidget(covariant GroupOpenIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.isOpen == widget.isOpen) {
      return;
    }

    isOpen = widget.isOpen;
    if (isOpen) {
      controller.play(duration: const Duration(milliseconds: 150));
    } else {
      controller.playReverse(duration: const Duration(milliseconds: 150));
    }
  }

  @override
  Widget build(BuildContext context) {
    return RotationTransition(
      turns: animation,
      child: const Icon(Icons.keyboard_arrow_left),
    );
  }
}
