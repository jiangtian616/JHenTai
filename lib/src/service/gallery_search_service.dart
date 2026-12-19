import 'dart:convert';

import 'package:dio/dio.dart';

import '../database/database.dart';

import '../enum/config_enum.dart';
import '../model/eh_raw_tag.dart';
import '../model/gallery_page.dart';
import '../model/search_config.dart';
import '../network/eh_request.dart';
import '../setting/preference_setting.dart';
import '../utils/eh_spider_parser.dart';
import 'local_config_service.dart';
import 'log.dart';
import 'search_history_service.dart';
import 'tag_translation_service.dart';

/// Shared search rules. The callers own their presentation and navigation state.
class GallerySearchService {
  static const searchConfigKey = 'search';
  static const dashboardConfigKey = 'DashboardPageLogic';

  static Future<SearchConfig?> loadConfig(String key) async {
    final saved = await localConfigService.read(configKey: ConfigEnum.searchConfig, subConfigKey: key);
    return saved == null ? null : SearchConfig.fromJson(jsonDecode(saved) as Map<String, dynamic>);
  }

  static Future<void> saveConfig(String key, SearchConfig config) async {
    await localConfigService.write(configKey: ConfigEnum.searchConfig, subConfigKey: key, value: jsonEncode(config));
  }

  static SearchConfig resolve(
    SearchConfig previous, {
    required SearchBehaviour behaviour,
    String? keyword,
    SearchConfig? preset,
    bool clearTagsForPartialSearch = false,
  }) {
    if (preset != null) {
      return preset.copyWith();
    }
    if (behaviour == SearchBehaviour.none) {
      return SearchConfig(keyword: keyword);
    }
    final result = previous.copyWith()..keyword = keyword;
    if (behaviour == SearchBehaviour.inheritPartially) {
      result.language = null;
      result.enableAllCategories();
      // Searches replacing the current page have always cleared its old tags.
      if (clearTagsForPartialSearch) {
        result.tags?.clear();
      }
    }
    return result;
  }

  static Future<GalleryPageInfo> requestPage({
    required SearchConfig config,
    String? redirectUrl,
    String? prevGid,
    String? nextGid,
    DateTime? seek,
  }) {
    return ehRequest.requestGalleryPage(
      url: redirectUrl,
      searchConfig: redirectUrl == null ? config : null,
      prevGid: prevGid,
      nextGid: nextGid,
      seek: seek,
      parser: EHSpiderParser.galleryPage2GalleryPageInfo,
    );
  }

  static Future<List<TagAutoCompletionMatch>> suggestTags(String keyword) async {
    if (keyword.trim().isEmpty) return [];
    if (tagTranslationService.isReady) {
      return await tagTranslationService.searchTags(keyword, limit: 100);
    } else {
      String lastPart = keyword.split(' ').last;
      String effectivePart = lastPart;
      String? operator;
      if (lastPart.startsWith('-') || lastPart.startsWith('~')) {
        operator = lastPart[0];
        effectivePart = lastPart.substring(1);
      }
      try {
        if (effectivePart.isEmpty) {
          return [];
        } else {
          List<EHRawTag> tags = await ehRequest.requestTagSuggestion(effectivePart, EHSpiderParser.tagSuggestion2TagList);
          return tags
              .map((t) => (
                    searchText: keyword,
                    matchStart: keyword.length - lastPart.length,
                    matchEnd: keyword.length,
                    tagData: TagData(namespace: t.namespace, key: t.key),
                    operator: operator,
                    score: 0.0,
                    namespaceMatch: t.namespace.contains(effectivePart)
                        ? (start: t.namespace.indexOf(effectivePart), end: t.namespace.indexOf(effectivePart) + effectivePart.length)
                        : null,
                    translatedNamespaceMatch: null,
                    keyMatch: t.key.contains(effectivePart)
                        ? (start: t.key.indexOf(effectivePart), end: t.key.indexOf(effectivePart) + effectivePart.length)
                        : null,
                    tagNameMatch: null,
                  ))
              .toList();
        }
      } on DioException catch (e) {
        log.error('Request tag suggestion failed', e);
        return [];
      }
    }
  }

  static Future<void> recordHistory(SearchConfig config) async {
    final phrase = config.computeFullKeywords();
    if (phrase.isNotEmpty) {
      await searchHistoryService.writeHistory(phrase);
    }
  }
}
