import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:extended_image/extended_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:get/get_core/src/get_main.dart';
import 'package:get/get_navigation/get_navigation.dart';
import 'package:get/get_rx/get_rx.dart';
import 'package:get/get_utils/get_utils.dart';
import 'package:jhentai/src/database/dao/archive_dao.dart';
import 'package:jhentai/src/database/dao/gallery_dao.dart';
import 'package:jhentai/src/extension/dio_exception_extension.dart';
import 'package:jhentai/src/network/eh_request.dart';
import 'package:jhentai/src/setting/archive_bot_setting.dart';
import 'package:jhentai/src/setting/network_setting.dart';
import 'package:jhentai/src/setting/preference_setting.dart';
import 'package:jhentai/src/setting/user_setting.dart';
import 'package:jhentai/src/utils/convert_util.dart';
import 'package:jhentai/src/utils/eh_spider_parser.dart';
import 'package:jhentai/src/utils/snack_util.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:retry/retry.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../database/database.dart';
import '../enum/config_enum.dart';
import '../model/archive_bot_response/archive_bot_response.dart';
import '../model/gallery_metadata.dart';
import '../network/archive_bot_request.dart';
import '../setting/advanced_setting.dart';
import '../utils/version_util.dart';
import '../widget/update_dialog.dart';
import 'jh_service.dart';
import 'local_config_service.dart';
import 'log.dart';

ScheduleService scheduleService = ScheduleService();

class ScheduleService with JHLifeCircleBeanErrorCatch implements JHLifeCircleBean {
  @override
  Future<void> doInitBean() async {}

  @override
  Future<void> doAfterBeanReady() async {
    Timer(const Duration(seconds: 3), _checkUpdate);
    Timer(const Duration(seconds: 10), refreshGalleryTags);
    Timer(const Duration(seconds: 10), refreshArchiveTags);
    Timer(const Duration(seconds: 5), clearOutdatedImageCache);
    Timer(const Duration(seconds: 1), _clearOutdatedGalleryImageHashCache);

    Timer(const Duration(seconds: 5), checkEHEvent);
    Timer.periodic(const Duration(minutes: 5), (_) => checkEHEvent());

    if (archiveBotSetting.botType.value.supportsCheckIn) {
      Timer(const Duration(seconds: 5), checkInArchiveBot);
      Timer.periodic(const Duration(minutes: 5), (_) => checkInArchiveBot());
    }
  }

  Future<void> _checkUpdate() async {
    if (advancedSetting.enableCheckUpdate.isFalse) {
      return;
    }

    String url = 'https://api.github.com/repos/jiangtian616/JHenTai/releases';
    String latestVersion;

    try {
      latestVersion = (await retry(
        () => ehRequest.get(url: url, parser: EHSpiderParser.githubReleasePage2LatestVersion),
        maxAttempts: 3,
      ))
          .trim()
          .split('+')[0];
    } on Exception catch (_) {
      log.info('check update failed');
      return;
    }

    String? dismissVersion = await localConfigService.read(configKey: ConfigEnum.dismissVersion);
    if (dismissVersion == latestVersion) {
      return;
    }

    PackageInfo packageInfo = await PackageInfo.fromPlatform();
    String currentVersion = 'v${packageInfo.version}'.trim();
    log.info('Latest version:[$latestVersion], current version: [$currentVersion], current build: [${packageInfo.buildNumber}]');

    if (compareVersion(currentVersion, latestVersion) >= 0) {
      return;
    }

    SchedulerBinding.instance.addPostFrameCallback((_) {
      Get.dialog(UpdateDialog(currentVersion: currentVersion, latestVersion: latestVersion));
    });
  }

  static const int _tagRefreshBatchSize = 25;

  Future<void> refreshGalleryTags() async {
    String refreshStartTime = DateTime.now().toString();
    await refreshTagsPaginated(
      label: 'refreshGalleryTags',
      batchSize: _tagRefreshBatchSize,
      fetchPage: (int offset, int limit) => GalleryDao.selectGalleriesForTagRefresh(
        limit,
        refreshBefore: refreshStartTime,
        offset: offset,
      ).then((galleries) => galleries.map((g) => (gid: g.gid, token: g.token)).toList()),
      fetchMetadatas: (batch) => ehRequest.requestGalleryMetadatas<List<GalleryMetadata>>(
        list: batch,
        parser: EHSpiderParser.galleryMetadataJson2GalleryMetadatas,
      ),
      updateMetadatas: (metadatas) {
        String now = DateTime.now().toString();
        String refreshTime = now.compareTo(refreshStartTime) < 0 ? refreshStartTime : now;
        return GalleryDao.batchUpdateGallery(
          metadatas
              .map(
                (m) => GalleryDownloadedCompanion(
                  gid: Value(m.galleryUrl.gid),
                  tags: Value(tagMap2TagString(m.tags)),
                  tagRefreshTime: Value(refreshTime),
                ),
              )
              .toList(),
        );
      },
    );
  }

  Future<void> refreshArchiveTags() async {
    String refreshStartTime = DateTime.now().toString();
    await refreshTagsPaginated(
      label: 'refreshArchiveTags',
      batchSize: _tagRefreshBatchSize,
      fetchPage: (int offset, int limit) => ArchiveDao.selectArchivesForTagRefresh(
        limit,
        refreshBefore: refreshStartTime,
        offset: offset,
      ).then((archives) => archives.map((a) => (gid: a.gid, token: a.token)).toList()),
      fetchMetadatas: (batch) => ehRequest.requestGalleryMetadatas<List<GalleryMetadata>>(
        list: batch,
        parser: EHSpiderParser.galleryMetadataJson2GalleryMetadatas,
      ),
      updateMetadatas: (metadatas) {
        String now = DateTime.now().toString();
        String refreshTime = now.compareTo(refreshStartTime) < 0 ? refreshStartTime : now;
        return ArchiveDao.batchUpdateArchive(
          metadatas
              .map(
                (m) => ArchiveDownloadedCompanion(
                  gid: Value(m.galleryUrl.gid),
                  tags: Value(tagMap2TagString(m.tags)),
                  tagRefreshTime: Value(refreshTime),
                ),
              )
              .toList(),
        );
      },
    );
  }

  @visibleForTesting
  Future<void> refreshTagsPaginated({
    required String label,
    int batchSize = _tagRefreshBatchSize,
    required Future<List<({int gid, String token})>> Function(int offset, int limit) fetchPage,
    required Future<List<GalleryMetadata>> Function(List<({int gid, String token})> batch) fetchMetadatas,
    required Future<void> Function(List<GalleryMetadata> metadatas) updateMetadatas,
  }) async {
    int pageNo = 1;
    int offset = 0;
    List<({int gid, String token})> page = await fetchPage(offset, batchSize);
    while (page.isNotEmpty) {
      List<({int gid, String token})> validBatch = page.where((t) => t.token.trim().isNotEmpty).toList();
      int emptyTokenCount = page.length - validBatch.length;
      if (emptyTokenCount > 0) {
        log.debug('$label skipped $emptyTokenCount items with empty token, pageNo: $pageNo');
      }

      if (validBatch.isEmpty) {
        offset += page.length;
      } else {
        try {
          List<GalleryMetadata> metadatas = await fetchMetadatas(validBatch);
          Set<int> updatedGids = {};
          if (metadatas.isNotEmpty) {
            await updateMetadatas(metadatas);
            updatedGids = metadatas.map((m) => m.galleryUrl.gid).toSet();
            log.trace('$label success, pageNo: $pageNo, gids: ${metadatas.map((m) => m.galleryUrl.gid).toList()}');
          }

          List<({int gid, String token})> skippedTargets = validBatch.where((t) => !updatedGids.contains(t.gid)).toList();
          if (skippedTargets.isNotEmpty) {
            log.warning('$label skipped invalid items, pageNo: $pageNo, items: $skippedTargets');
          }

          /// Only un-updated rows remain in the query working set, so advance offset by them.
          offset += emptyTokenCount + skippedTargets.length;
        } catch (e) {
          log.warning('$label error, pageNo: $pageNo, items: $validBatch', e, true);
          offset += page.length;
        }
      }

      pageNo++;
      page = await fetchPage(offset, batchSize);
    }
  }

  Future<void> clearOutdatedImageCache() async {
    Directory cacheImageDirectory = Directory(join((await getTemporaryDirectory()).path, cacheImageFolderName));

    if (!cacheImageDirectory.existsSync()) {
      return;
    }

    int count = 0;
    cacheImageDirectory.list().forEach((FileSystemEntity entity) {
      if (entity is File && DateTime.now().difference(entity.lastAccessedSync()) > networkSetting.cacheImageExpireDuration.value) {
        entity.delete();
        count++;
      }
    }).then((_) => log.info('Clear outdated image cache success, count: $count'));
  }

  Future<void> _clearOutdatedGalleryImageHashCache() async {
    DateTime thresholdTime = DateTime.now().subtract(const Duration(days: 3));
    String thresholdTimeStr = thresholdTime.toString();

    return appDb.managers.localConfig
        .filter((config) => config.configKey.equals(ConfigEnum.galleryImageHash.key) & config.utime.column.isSmallerThanValue(thresholdTimeStr))
        .delete()
        .then((value) => value > 0);
  }

  Future<void> checkEHEvent() async {
    if (!userSetting.hasLoggedIn()) {
      return;
    }

    if (preferenceSetting.showHVInfo.isFalse && preferenceSetting.showDawnInfo.isFalse) {
      return;
    }

    ({String? dawnInfo, String? hvUrl}) eventInfo;
    try {
      eventInfo = await retry(
        () => ehRequest.requestNews(EHSpiderParser.newsPage2Event),
        retryIf: (e) => e is DioException,
        maxAttempts: 3,
      );
    } catch (e) {
      log.warning('ScheduleService checkDawn failed', e);
      return;
    }

    if (preferenceSetting.showDawnInfo.isTrue && eventInfo.dawnInfo != null) {
      log.info('Check dawn success: ${eventInfo.dawnInfo}');
      snack(
        'dawnOfaNewDay'.tr,
        eventInfo.dawnInfo!,
        isShort: false,
      );
    }

    if (preferenceSetting.showHVInfo.isTrue && eventInfo.hvUrl != null) {
      log.info('Encounter a monster: ${eventInfo.hvUrl}');
      snack(
        'encounterMonster'.tr,
        'encounterMonsterHint'.tr,
        onPressed: () => launchUrlString(eventInfo.hvUrl!, mode: LaunchMode.externalApplication),
        isShort: false,
      );
    }
  }

  Future<void> checkInArchiveBot() async {
    if (!archiveBotSetting.isReady) {
      return;
    }
    if (!archiveBotSetting.botType.value.supportsCheckIn) {
      return;
    }

    try {
      ArchiveBotResponse response = await archiveBotRequest.requestCheckIn(
        botType: archiveBotSetting.botType.value,
        apiAddress: archiveBotSetting.apiAddress.value!,
        apiKey: archiveBotSetting.apiKey.value!,
      );
      log.debug('Auto Checkin response: $response');
      if (response.isSuccess) {
        final checkInVO = archiveBotSetting.botType.value.parseCheckIn(response.data);
        snack('checkInSuccess'.tr, 'checkInSuccessHint'.trArgs([checkInVO.getGP.toString(), checkInVO.currentGP.toString()]));
      }
    } on DioException catch (e) {
      log.error('Failed to auto checkin', e.errorMsg, e.stackTrace);
    } catch (e) {
      log.error('Failed to auto checkin', e.toString(), StackTrace.current);
    }
  }
}
