import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/exception/eh_parse_exception.dart';
import 'package:jhentai/src/model/gallery_metadata.dart';
import 'package:jhentai/src/service/log.dart';
import 'package:jhentai/src/service/path_service.dart';
import 'package:jhentai/src/service/schedule_service.dart';
import 'package:jhentai/src/utils/eh_spider_parser.dart';
import 'package:path/path.dart' as p;

Map<String, dynamic> _validMetadataItem({
  int gid = 1626577,
  String token = '349975951a',
  List<String> tags = const ['language:chinese', 'artist:nameless peasant', 'misc_tag'],
  String uploader = 'NamelessPeasant',
  bool expunged = false,
}) {
  return {
    'gid': gid,
    'token': token,
    'title': 'Sample Title $gid',
    'title_jpn': 'サンプル $gid',
    'category': 'Misc',
    'thumb': 'https://ehgt.org/w/00/781/98611-ku6sgfj0.webp',
    'uploader': uploader,
    'posted': '1588383376',
    'filecount': '68',
    'filesize': 21581690,
    'expunged': expunged,
    'rating': '4.73',
    'torrentcount': '0',
    'tags': tags,
  };
}

void main() {
  group('EHSpiderParser gallery metadata parsers', () {
    test('galleryMetadataJson2GalleryMetadatas skips per-item error objects and keeps valid galleries', () {
      final String payload = json.encode({
        'gmetadata': [
          _validMetadataItem(gid: 1626577, token: '349975951a'),
          {'gid': 1727325, 'error': 'Key missing, or incorrect key provided.'},
          {'gid': 9000002, 'error': 'invalid or malformed arguments'},
          _validMetadataItem(
            gid: 1626588,
            token: '49c3065179',
            tags: const ['language:translated', 'language:english', 'parody:re:zero'],
            uploader: '(Disowned)',
            expunged: true,
          ),
        ],
      });

      final List<GalleryMetadata> result = EHSpiderParser.galleryMetadataJson2GalleryMetadatas(Headers(), payload);

      expect(result, hasLength(2));
      expect(result[0].galleryUrl.gid, 1626577);
      expect(result[0].galleryUrl.token, '349975951a');
      expect(result[0].language, 'chinese');
      expect(result[0].uploader, 'NamelessPeasant');
      expect(result[0].tags['temp']?.map((t) => t.tagData.key), ['misc_tag']);

      expect(result[1].galleryUrl.gid, 1626588);
      expect(result[1].language, 'english');
      expect(result[1].uploader, isNull);
      expect(result[1].isExpunged, isTrue);
      expect(result[1].tags['parody']?.map((t) => t.tagData.key), ['re:zero']);
    });

    test('galleryMetadataJson2GalleryMetadatas returns empty list when all items have errors', () {
      final String payload = json.encode({
        'gmetadata': [
          {'gid': 9000002, 'error': 'invalid or malformed arguments'},
          {'gid': 1727325, 'error': 'Key missing, or incorrect key provided.'},
        ],
      });

      final List<GalleryMetadata> result = EHSpiderParser.galleryMetadataJson2GalleryMetadatas(Headers(), payload);
      expect(result, isEmpty);
    });

    test('galleryMetadataJson2GalleryMetadatas accepts already-decoded Map and empty tags list', () {
      final Map<String, dynamic> payload = {
        'gmetadata': [
          _validMetadataItem(gid: 100, token: 'abcdef1234', tags: const []),
        ],
      };

      final List<GalleryMetadata> result = EHSpiderParser.galleryMetadataJson2GalleryMetadatas(Headers(), payload);
      expect(result, hasLength(1));
      expect(result.first.tags, isEmpty);
      expect(result.first.language, 'Japanese');
    });

    test('galleryMetadataJson2GalleryMetadatas throws EHParseException on top-level API error or empty gmetadata', () {
      expect(
        () => EHSpiderParser.galleryMetadataJson2GalleryMetadatas(Headers(), json.encode({'error': 'Invalid request'})),
        throwsA(isA<EHParseException>()),
      );
      expect(
        () => EHSpiderParser.galleryMetadataJson2GalleryMetadatas(Headers(), json.encode({'gmetadata': []})),
        throwsA(isA<EHParseException>()),
      );
    });

    test('galleryMetadataJson2GalleryMetadata throws EHParseException instead of TypeError on error item', () {
      final String payload = json.encode({
        'gmetadata': [
          {'gid': 1727325, 'error': 'Key missing, or incorrect key provided.'},
        ],
      });

      expect(
        () => EHSpiderParser.galleryMetadataJson2GalleryMetadata(Headers(), payload),
        throwsA(isA<EHParseException>()),
      );
    });

    test('galleryMetadataJson2FileSizeAndPosted parses valid item and throws EHParseException on error item', () {
      final String validPayload = json.encode({
        'gmetadata': [_validMetadataItem()],
      });
      final ({int filesize, int posted}) parsed = EHSpiderParser.galleryMetadataJson2FileSizeAndPosted(Headers(), validPayload);
      expect(parsed.filesize, 21581690);
      expect(parsed.posted, 1588383376);

      final String errorPayload = json.encode({
        'gmetadata': [
          {'gid': 1727325, 'error': 'Key missing, or incorrect key provided.'},
        ],
      });
      expect(
        () => EHSpiderParser.galleryMetadataJson2FileSizeAndPosted(Headers(), errorPayload),
        throwsA(isA<EHParseException>()),
      );
    });
  });

  group('ScheduleService.refreshTagsPaginated', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('jhentai_tag_refresh_test_');
      Directory(p.join(tempRoot.path, 'logs')).createSync();
      pathService.appSupportDir = tempRoot;
      pathService.appDocDir = tempRoot;
      log.logDirPath = null;
    });

    tearDown(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (log.logDirPath != null) {
        await log.clear();
      }
      log.logDirPath = null;
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('paginates by 25 without skipping or repeating rows as tagRefreshTime updates', () async {
      const String refreshBefore = '2026-12-26 12:00:00.000000';
      const String refreshedTime = '2026-12-26 12:00:01.000000';

      final List<({int gid, String token, String? tagRefreshTime})> rows = [
        (gid: 9000001, token: '', tagRefreshTime: null),
        (gid: 9000002, token: '   ', tagRefreshTime: null),
        for (int i = 1; i <= 52; i++)
          (
            gid: i,
            token: 'tok_${i.toString().padLeft(6, '0')}',
            tagRefreshTime: i <= 20 ? null : '2026-01-01 00:00:00.000000',
          ),
      ];

      final List<List<int>> requestedBatches = [];
      final List<int> updatedGids = [];
      final List<int> fetchedPageSizes = [];

      await ScheduleService().refreshTagsPaginated(
        label: 'testRefresh',
        batchSize: 25,
        fetchPage: (int offset, int limit) async {
          final List<({int gid, String token, String? tagRefreshTime})> eligible = rows
              .where((r) => (r.tagRefreshTime == null || r.tagRefreshTime!.compareTo(refreshBefore) < 0) && r.token.isNotEmpty)
              .toList()
            ..sort((a, b) {
              if (a.tagRefreshTime == null && b.tagRefreshTime != null) {
                return -1;
              }
              if (a.tagRefreshTime != null && b.tagRefreshTime == null) {
                return 1;
              }
              final int timeCmp = (a.tagRefreshTime ?? '').compareTo(b.tagRefreshTime ?? '');
              return timeCmp != 0 ? timeCmp : a.gid.compareTo(b.gid);
            });

          final List<({int gid, String token})> page = eligible.skip(offset).take(limit).map((r) => (gid: r.gid, token: r.token)).toList();
          fetchedPageSizes.add(page.length);
          return page;
        },
        fetchMetadatas: (batch) async {
          requestedBatches.add(batch.map((b) => b.gid).toList());
          if (requestedBatches.length == 2) {
            throw Exception('transient network error');
          }

          final List<Map<String, dynamic>> gmetadata = batch.map((b) {
            if (b.gid == 3) {
              return <String, dynamic>{'gid': b.gid, 'error': 'Key missing, or incorrect key provided.'};
            }
            return _validMetadataItem(gid: b.gid, token: b.token);
          }).toList();

          return EHSpiderParser.galleryMetadataJson2GalleryMetadatas(
            Headers(),
            json.encode({'gmetadata': gmetadata}),
          );
        },
        updateMetadatas: (metadatas) async {
          final Set<int> gids = metadatas.map((m) => m.galleryUrl.gid).toSet();
          updatedGids.addAll(gids);
          for (int i = 0; i < rows.length; i++) {
            if (gids.contains(rows[i].gid)) {
              rows[i] = (gid: rows[i].gid, token: rows[i].token, tagRefreshTime: refreshedTime);
            }
          }
        },
      );

      // Every DB query respects LIMIT 25
      expect(fetchedPageSizes.every((size) => size <= 25), isTrue);

      // All 52 valid targets requested exactly once across 3 batches (whitespace token skipped in batch 1)
      expect(requestedBatches.expand((b) => b).toList(), [for (int i = 1; i <= 52; i++) i]);
      expect(requestedBatches.expand((b) => b).toSet().length, 52);

      // Batch 1 (gids 1..24 + whitespace 9000002): 23 updated (gid 3 skipped)
      // Batch 2 (gids 25..49): threw transient error -> none updated
      // Batch 3 (gids 50..52): 3 updated
      expect(updatedGids, [
        for (int i = 1; i <= 24; i++)
          if (i != 3) i,
        50,
        51,
        52,
      ]);
    });
  });
}
