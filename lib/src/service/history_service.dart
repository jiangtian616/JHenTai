import 'dart:convert';

import 'package:jhentai/src/database/dao/gallery_history_dao.dart';
import 'package:jhentai/src/database/database.dart';
import 'package:jhentai/src/extension/list_extension.dart';
import 'package:jhentai/src/model/gallery_history_model.dart';
import 'jh_service.dart';
import 'log.dart';

HistoryService historyService = HistoryService();

class HistoryService with JHLifeCircleBeanErrorCatch implements JHLifeCircleBean {
  static const String historyUpdateId = 'historyUpdateId';

  static const int pageSize = 100;

  int revision = 0;

  @override
  Future<void> doInitBean() async {}

  @override
  Future<void> doAfterBeanReady() async {}

  Future<int> getPageCount() async {
    int totalCount = await GalleryHistoryDao.selectTotalCount();
    return totalCount == 0 ? 0 : (totalCount - 1) ~/ pageSize + 1;
  }

  Future<List<GalleryHistoryModel>> getByPageIndex(int pageIndex) async {
    List<GalleryHistoryV2Data> historys = await GalleryHistoryDao.selectByPageIndex(pageIndex, pageSize);
    final result = <GalleryHistoryModel>[];
    for (final h in historys) {
      try {
        final decoded = jsonDecode(h.jsonBody);
        if (decoded is Map) {
          result.add(GalleryHistoryModel.fromJson(Map<String, dynamic>.from(decoded)));
        }
      } catch (e, s) {
        log.error('Parse history failed for gid=${h.gid}', e, s);
      }
    }
    return result;
  }

  Future<List<GalleryHistoryV2Data>> getLatest10000RawHistory() async {
    return appDb.managers.galleryHistoryV2.orderBy((o) => o.lastReadTime.desc() & o.gid.desc()).limit(10000).get();
  }

  Future<void> record(GalleryHistoryModel gallery) async {
    log.trace('Record history: ${gallery.galleryUrl.gid}');

    try {
      await GalleryHistoryDao.replaceHistory(
        GalleryHistoryV2Data(
          gid: gallery.galleryUrl.gid,
          jsonBody: jsonEncode(gallery),
          lastReadTime: DateTime.now().toString(),
        ),
      );
      revision++;
    } on Exception catch (e) {
      log.error('Record history failed!', e);
    }
  }

  Future<void> batchRecord(List<GalleryHistoryV2Data> galleries) async {
    log.trace('Batch record history, size: ${galleries.length}');

    try {
      for (List<GalleryHistoryV2Data> partition in galleries.partition(2000)) {
        await GalleryHistoryDao.batchReplaceHistory(partition);
        await Future.delayed(const Duration(milliseconds: 200));
      }
      revision++;
    } on Exception catch (e) {
      log.error('Record history failed!', e);
    }
  }

  Future<bool> delete(int gid) async {
    log.info('Delete history: $gid');

    final deleted = await GalleryHistoryDao.deleteHistory(gid) > 0;
    if (deleted) {
      revision++;
    }
    return deleted;
  }

  Future<bool> deleteAll() async {
    log.info('Delete all historys');
    final deleted = await GalleryHistoryDao.deleteAllHistory() > 0;
    if (deleted) {
      revision++;
    }
    return deleted;
  }
}
