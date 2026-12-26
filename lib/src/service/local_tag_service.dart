import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jhentai/src/config/ui_config.dart';
import 'package:jhentai/src/database/database.dart';
import 'package:jhentai/src/enum/config_enum.dart';
import 'package:jhentai/src/extension/get_logic_extension.dart';
import 'package:jhentai/src/model/gallery_tag.dart';
import 'package:jhentai/src/model/tag_set.dart';
import 'package:jhentai/src/service/jh_service.dart';
import 'package:jhentai/src/service/local_block_rule_service.dart';
import 'package:jhentai/src/service/log.dart';

LocalTagService localTagService = LocalTagService();

/// Manages unlimited locally-stored subscribed (watched & hidden) tags.
/// Provides O(1) lookup, tag coloring, hidden-tag blocking via [ExtraBlockRuleProvider],
/// and batched search-query construction for the local subscribed feed.
class LocalTagService extends GetxController with JHLifeCircleBeanWithConfigStorage implements JHLifeCircleBean, ExtraBlockRuleProvider {
  static const int localTagSetNo = -1;
  static const int defaultMaxTagsPerQuery = 10;
  static const int defaultMaxQueryLength = 190;

  bool enable = true;
  Color? backgroundColor;
  List<WatchedTag> tags = [];
  final Map<String, WatchedTag> _tagMap = {};
  int _nextTagId = 1;

  @override
  ConfigEnum get configEnum => ConfigEnum.localTagSets;

  @override
  List<JHLifeCircleBean> get initDependencies => super.initDependencies..add(localBlockRuleService);

  @override
  Future<void> doInitBean() async {
    Get.put(this, permanent: true);
    localBlockRuleService.registerExtraBlockRuleProvider(this);
  }

  @override
  void doAfterBeanReady() {}

  /// Overridable hook so unit tests can bypass [LogService] file initialization.
  @protected
  void logInfo(String message) {
    log.info(message);
  }

  static String tagKey(String namespace, String key) => '$namespace:$key';

  @override
  void applyBeanConfig(String configString) {
    final dynamic decoded = jsonDecode(configString);
    if (decoded is! Map) {
      return;
    }

    enable = decoded['enable'] is bool ? decoded['enable'] as bool : true;
    final dynamic rawBgColor = decoded['backgroundColor'];
    backgroundColor = rawBgColor is int ? Color(rawBgColor) : null;

    final List<WatchedTag> loadedTags = [];
    final Map<String, WatchedTag> loadedMap = {};
    int maxTagId = 0;

    final dynamic rawTags = decoded['tags'];
    if (rawTags is List) {
      for (final dynamic item in rawTags) {
        if (item is! Map) {
          continue;
        }
        final dynamic namespace = item['namespace'];
        final dynamic key = item['key'];
        if (namespace is! String || key is! String || key.isEmpty) {
          continue;
        }

        final String mapKey = tagKey(namespace, key);
        if (loadedMap.containsKey(mapKey)) {
          continue;
        }

        final int tagId = item['tagId'] is int && (item['tagId'] as int) > 0 ? item['tagId'] as int : ++maxTagId;
        if (tagId > maxTagId) {
          maxTagId = tagId;
        }

        final dynamic rawTagColor = item['backgroundColor'];
        final WatchedTag tag = WatchedTag(
          tagId: tagId,
          tagData: TagData(namespace: namespace, key: key),
          watched: item['watched'] is bool ? item['watched'] as bool : true,
          hidden: item['hidden'] is bool ? item['hidden'] as bool : false,
          weight: item['weight'] is int ? (item['weight'] as int).clamp(-99, 99) : 10,
          backgroundColor: rawTagColor is int ? Color(rawTagColor) : null,
        );
        loadedTags.add(tag);
        loadedMap[mapKey] = tag;
      }
    }

    tags = loadedTags;
    _tagMap
      ..clear()
      ..addAll(loadedMap);
    _nextTagId = maxTagId + 1;
  }

  @override
  String toConfigString() {
    return jsonEncode({
      'version': 1,
      'enable': enable,
      'backgroundColor': backgroundColor?.toARGB32(),
      'tags': tags
          .map((tag) => {
                'tagId': tag.tagId,
                'namespace': tag.tagData.namespace,
                'key': tag.tagData.key,
                'watched': tag.watched,
                'hidden': tag.hidden,
                'weight': tag.weight,
                'backgroundColor': tag.backgroundColor?.toARGB32(),
              })
          .toList(),
    });
  }

  WatchedTag? findTag(String namespace, String key) => _tagMap[tagKey(namespace, key)];

  WatchedTag? findTagByData(TagData tagData) => findTag(tagData.namespace, tagData.key);

  ({Color? tagSetBackGroundColor, WatchedTag tag})? getLocalTagByTagData(TagData tagData) {
    if (!enable) {
      return null;
    }
    final WatchedTag? tag = findTagByData(tagData);
    if (tag == null) {
      return null;
    }
    return (tagSetBackGroundColor: backgroundColor, tag: tag);
  }

  List<WatchedTag> get watchedTags => tags.where((t) => t.watched).toList();

  List<WatchedTag> get hiddenTags => tags.where((t) => t.hidden).toList();

  Future<WatchedTag> addOrUpdateTag({
    required TagData tagData,
    bool watched = true,
    bool hidden = false,
    int weight = 10,
    Color? backgroundColor,
  }) async {
    final String mapKey = tagKey(tagData.namespace, tagData.key);
    final WatchedTag? existing = _tagMap[mapKey];
    final int clampedWeight = weight.clamp(-99, 99);

    if (existing != null) {
      final TagData mergedTagData = tagData.tagName != null ? tagData.copyWith() : existing.tagData.copyWith();
      final WatchedTag updated = WatchedTag(
        tagId: existing.tagId,
        tagData: mergedTagData,
        watched: watched,
        hidden: hidden,
        weight: clampedWeight,
        backgroundColor: backgroundColor ?? existing.backgroundColor,
      );
      final int index = tags.indexWhere((t) => t.tagId == existing.tagId);
      if (index != -1) {
        tags[index] = updated;
      } else {
        tags.insert(0, updated);
      }
      _tagMap[mapKey] = updated;
      logInfo('Update local subscribed tag: $mapKey, watched:$watched, hidden:$hidden');
      await saveBeanConfig();
      updateSafely();
      return updated;
    }

    final WatchedTag created = WatchedTag(
      tagId: _nextTagId++,
      tagData: tagData.copyWith(),
      watched: watched,
      hidden: hidden,
      weight: clampedWeight,
      backgroundColor: backgroundColor,
    );
    tags.insert(0, created);
    _tagMap[mapKey] = created;
    logInfo('Add local subscribed tag: $mapKey, watched:$watched, hidden:$hidden');
    await saveBeanConfig();
    updateSafely();
    return created;
  }

  Future<bool> updateTag(WatchedTag newTag) async {
    final String mapKey = tagKey(newTag.tagData.namespace, newTag.tagData.key);
    int index = tags.indexWhere((t) => t.tagId == newTag.tagId);
    if (index == -1) {
      index = tags.indexWhere((t) => tagKey(t.tagData.namespace, t.tagData.key) == mapKey);
    }
    if (index == -1) {
      return false;
    }

    final WatchedTag oldTag = tags[index];
    final String oldKey = tagKey(oldTag.tagData.namespace, oldTag.tagData.key);
    if (oldKey != mapKey) {
      _tagMap.remove(oldKey);
    }

    final WatchedTag normalized = WatchedTag(
      tagId: newTag.tagId,
      tagData: newTag.tagData.copyWith(),
      watched: newTag.watched,
      hidden: newTag.hidden,
      weight: newTag.weight.clamp(-99, 99),
      backgroundColor: newTag.backgroundColor,
    );
    tags[index] = normalized;
    _tagMap[mapKey] = normalized;
    logInfo('Update local tag: $mapKey, watched:${normalized.watched}, hidden:${normalized.hidden}, weight:${normalized.weight}');
    await saveBeanConfig();
    updateSafely();
    return true;
  }

  Future<bool> removeTag(String namespace, String key) async {
    final String mapKey = tagKey(namespace, key);
    final WatchedTag? removed = _tagMap.remove(mapKey);
    if (removed == null) {
      return false;
    }

    tags.removeWhere((t) => t.tagId == removed.tagId || tagKey(t.tagData.namespace, t.tagData.key) == mapKey);
    logInfo('Remove local subscribed tag: $mapKey');
    await saveBeanConfig();
    updateSafely();
    return true;
  }

  Future<bool> removeTagById(int tagId) async {
    final int index = tags.indexWhere((t) => t.tagId == tagId);
    if (index == -1) {
      return false;
    }

    final WatchedTag removed = tags.removeAt(index);
    final String mapKey = tagKey(removed.tagData.namespace, removed.tagData.key);
    _tagMap.remove(mapKey);
    logInfo('Remove local subscribed tag by id($tagId): $mapKey');
    await saveBeanConfig();
    updateSafely();
    return true;
  }

  Future<void> updateDefaultColor(Color? newColor) async {
    backgroundColor = newColor;
    logInfo('Update local tag set default color: $newColor');
    await saveBeanConfig();
    updateSafely();
  }

  Future<void> updateEnable(bool value) async {
    enable = value;
    logInfo('Update local tag set enable: $value');
    await saveBeanConfig();
    updateSafely();
  }

  Future<void> clearAll() async {
    tags.clear();
    _tagMap.clear();
    logInfo('Clear all local subscribed tags');
    await saveBeanConfig();
    updateSafely();
  }

  @override
  LocalBlockTargetEnum get target => LocalBlockTargetEnum.gallery;

  @override
  Map<String, List<LocalBlockRule>> get extraGroupedRules {
    if (!enable) {
      return {};
    }

    final Map<String, List<LocalBlockRule>> rules = {};
    for (final WatchedTag tag in tags) {
      if (!tag.hidden) {
        continue;
      }
      final String expression = '${tag.tagData.namespace}:${tag.tagData.key}';
      // Each hidden tag uses its own groupId because rules sharing a groupId are ANDed.
      rules['localHiddenTag::$expression'] = [
        LocalBlockRule(
          target: LocalBlockTargetEnum.gallery,
          attribute: LocalBlockAttributeEnum.tag,
          pattern: LocalBlockPatternEnum.equal,
          expression: expression,
        ),
      ];
    }
    return rules;
  }

  static void applyTagColor(GalleryTag tag, ({Color? tagSetBackGroundColor, WatchedTag tag}) tagInfo) {
    final Color? backGroundColor = tagInfo.tag.backgroundColor ?? tagInfo.tagSetBackGroundColor;
    final bool hidden = tagInfo.tag.hidden || tagInfo.tag.weight < 0;
    tag.backgroundColor = backGroundColor ?? (hidden ? UIConfig.ehHiddenTagDefaultBackGroundColor : UIConfig.ehWatchedTagDefaultBackGroundColor);
    tag.color = backGroundColor == null
        ? const Color(0xFFF1F1F1)
        : ThemeData.estimateBrightnessForColor(backGroundColor) == Brightness.light
            ? const Color.fromRGBO(9, 9, 9, 1)
            : const Color(0xFFF1F1F1);
  }

  /// Splits watched tags into OR-joined E-Hentai search query chunks
  /// obeying both [maxTagsPerQuery] and [maxQueryLength] limits.
  static List<({String query, List<WatchedTag> tags})> buildQueryChunks(
    List<WatchedTag> watchedTags, {
    int maxTagsPerQuery = defaultMaxTagsPerQuery,
    int maxQueryLength = defaultMaxQueryLength,
  }) {
    if (watchedTags.isEmpty) {
      return const [];
    }

    final List<({String query, List<WatchedTag> tags})> chunks = [];
    final List<WatchedTag> currentTags = [];
    final StringBuffer currentBuffer = StringBuffer();

    for (final WatchedTag tag in watchedTags) {
      final String term = tag.tagData.namespace.isEmpty
          ? '~"${tag.tagData.key}\$"'
          : '~${tag.tagData.namespace}:"${tag.tagData.key}\$"';

      final int addedLength = currentTags.isEmpty ? term.length : term.length + 1;
      final bool exceedsCount = currentTags.length >= maxTagsPerQuery;
      final bool exceedsLength = currentTags.isNotEmpty && (currentBuffer.length + addedLength > maxQueryLength);

      if (exceedsCount || exceedsLength) {
        chunks.add((query: currentBuffer.toString(), tags: List.unmodifiable(currentTags)));
        currentTags.clear();
        currentBuffer.clear();
      }

      if (currentTags.isNotEmpty) {
        currentBuffer.write(' ');
      }
      currentBuffer.write(term);
      currentTags.add(tag);
    }

    if (currentTags.isNotEmpty) {
      chunks.add((query: currentBuffer.toString(), tags: List.unmodifiable(currentTags)));
    }

    return chunks;
  }

  /// Parses comma-separated `namespace:key` strings into deduplicated [TagData] entries.
  static List<TagData> parseRawTagInput(String input) {
    final List<TagData> result = [];
    final Set<String> seen = {};

    for (final String rawSegment in input.split(',')) {
      final String segment = rawSegment.trim();
      if (segment.isEmpty) {
        continue;
      }

      final int colonIndex = segment.indexOf(':');
      if (colonIndex <= 0 || colonIndex >= segment.length - 1) {
        continue;
      }

      final String namespace = segment.substring(0, colonIndex).trim();
      String key = segment.substring(colonIndex + 1).trim();
      if (key.startsWith('"') && key.endsWith('"') && key.length >= 2) {
        key = key.substring(1, key.length - 1).trim();
      }
      if (namespace.isEmpty || key.isEmpty) {
        continue;
      }

      final String mapKey = tagKey(namespace, key);
      if (seen.add(mapKey)) {
        result.add(TagData(namespace: namespace, key: key));
      }
    }

    return result;
  }
}
