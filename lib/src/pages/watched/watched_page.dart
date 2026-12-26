import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/pages/watched/watched_page_state.dart';

import '../../routes/routes.dart';
import '../../service/local_tag_service.dart';
import '../../utils/route_util.dart';
import '../base/base_page.dart';
import 'watched_page_logic.dart';

class WatchedPage extends BasePage {
  const WatchedPage({
    Key? key,
    bool showMenuButton = false,
    bool showTitle = false,
    String? name,
  }) : super(
          key: key,
          showMenuButton: showMenuButton,
          showJumpButton: true,
          showFilterButton: true,
          showTitle: showTitle,
          showScroll2TopButton: true,
          name: name,
        );

  @override
  WatchedPageLogic get logic => Get.put<WatchedPageLogic>(WatchedPageLogic(), permanent: true);

  @override
  WatchedPageState get state => Get.find<WatchedPageLogic>().state;

  @override
  AppBar? buildAppBar(BuildContext context) {
    return AppBar(
      title: Text(
        state.source == WatchedSource.local
            ? 'localTagSet'.tr
            : (showTitle && name != null ? name! : 'watched'.tr),
      ),
      centerTitle: true,
      leading: showMenuButton ? super.buildAppBarMenuButton(context) : null,
      actions: [
        if (state.source == WatchedSource.local)
          IconButton(
            icon: const Icon(Icons.bookmarks_outlined, size: 22),
            tooltip: 'localTagSet'.tr,
            onPressed: () => toRoute(Routes.tagSets, arguments: LocalTagService.localTagSetNo),
          ),
        ...super.buildAppBarActions(),
        PopupMenuButton<WatchedSource>(
          tooltip: '',
          initialValue: state.source,
          onSelected: logic.handleChangeSource,
          itemBuilder: (_) => [
            PopupMenuItem<WatchedSource>(
              value: WatchedSource.online,
              child: Center(child: Text('onlineWatched'.tr)),
            ),
            PopupMenuItem<WatchedSource>(
              value: WatchedSource.local,
              child: Center(child: Text('localTagSet'.tr)),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget buildBody(BuildContext context) {
    if (state.source != WatchedSource.local) {
      return super.buildBody(context);
    }

    return GetBuilder<LocalTagService>(
      builder: (_) {
        final chunks = logic.localQueryChunks;
        if (chunks.length <= 1) {
          return super.buildBody(context);
        }

        final int selectedBatch = state.currentLocalBatchIndex.clamp(0, chunks.length - 1);
        return Column(
          children: [
            SizedBox(
              height: 44,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                itemCount: chunks.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, int index) => ChoiceChip(
                  label: Text('localTagSetBatch'.trArgs(['${index + 1}', '${chunks[index].tags.length}'])),
                  selected: index == selectedBatch,
                  onSelected: (_) => logic.handleChangeLocalBatch(index),
                ),
              ),
            ),
            Expanded(child: super.buildBody(context)),
          ],
        );
      },
    );
  }

  @override
  Widget buildCenterStatusIndicator() {
    if (state.source == WatchedSource.local && localTagService.watchedTags.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('localWatchedEmptyHint'.tr, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                icon: const Icon(Icons.bookmarks_outlined, size: 18),
                label: Text('localTagSet'.tr),
                onPressed: () => toRoute(Routes.tagSets, arguments: LocalTagService.localTagSetNo),
              ),
            ],
          ),
        ),
      );
    }

    return super.buildCenterStatusIndicator();
  }
}
