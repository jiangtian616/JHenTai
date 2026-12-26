import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/config/ui_config.dart';
import 'package:jhentai/src/database/database.dart';
import 'package:jhentai/src/model/gallery_tag.dart';
import 'package:jhentai/src/model/tag_set.dart';
import 'package:jhentai/src/service/local_block_rule_service.dart';
import 'package:jhentai/src/service/local_tag_service.dart';

class _TestLocalTagService extends LocalTagService {
  int saveCount = 0;

  @override
  Future<int> saveBeanConfig() async {
    saveCount++;
    return 1;
  }

  @override
  void logInfo(String message) {}
}

void main() {
  test('add, find, update, remove tags and support more than 1000 tags', () async {
    final _TestLocalTagService service = _TestLocalTagService();

    for (int i = 0; i < 1500; i++) {
      await service.addOrUpdateTag(
        tagData: TagData(namespace: 'artist', key: 'tag_$i'),
        watched: true,
      );
    }

    expect(service.tags.length, 1500);
    expect(service.watchedTags.length, 1500);
    expect(service.saveCount, 1500);
    expect(service.findTag('artist', 'tag_1499')?.tagId, 1500);
    expect(service.findTag('artist', 'missing'), isNull);

    final WatchedTag existing = service.findTag('artist', 'tag_42')!;
    final WatchedTag edited = existing.copyWith(
      watched: false,
      hidden: true,
      weight: -20,
      backgroundColor: const Color(0xFFDF4646),
    );
    expect(await service.updateTag(edited), isTrue);
    expect(service.findTag('artist', 'tag_42')?.hidden, isTrue);
    expect(service.findTag('artist', 'tag_42')?.weight, -20);
    expect(service.hiddenTags.length, 1);

    expect(await service.removeTag('artist', 'tag_42'), isTrue);
    expect(service.tags.length, 1499);
    expect(service.findTag('artist', 'tag_42'), isNull);
    expect(await service.removeTag('artist', 'tag_42'), isFalse);

    final WatchedTag toDeleteById = service.findTag('artist', 'tag_100')!;
    expect(await service.removeTagById(toDeleteById.tagId), isTrue);
    expect(service.findTag('artist', 'tag_100'), isNull);
  });

  test('json serialization round-trip preserves settings, tags, and monotonic tagId', () async {
    final _TestLocalTagService source = _TestLocalTagService();
    await source.updateDefaultColor(const Color(0xFF3377FF));
    await source.addOrUpdateTag(
      tagData: const TagData(namespace: 'female', key: 'ponytail'),
      watched: true,
      hidden: false,
      weight: 25,
      backgroundColor: const Color(0xFF17B91B),
    );
    await source.addOrUpdateTag(
      tagData: const TagData(namespace: 'male', key: 'yaoi'),
      watched: false,
      hidden: true,
      weight: -50,
    );

    final String json = source.toConfigString();

    final _TestLocalTagService restored = _TestLocalTagService();
    restored.applyBeanConfig(json);

    expect(restored.enable, isTrue);
    expect(restored.backgroundColor, const Color(0xFF3377FF));
    expect(restored.tags.length, 2);
    expect(restored.findTag('female', 'ponytail')?.weight, 25);
    expect(restored.findTag('female', 'ponytail')?.backgroundColor, const Color(0xFF17B91B));
    expect(restored.findTag('male', 'yaoi')?.hidden, isTrue);

    final WatchedTag nextTag = await restored.addOrUpdateTag(
      tagData: const TagData(namespace: 'language', key: 'chinese'),
    );
    expect(nextTag.tagId, greaterThan(2));
  });

  test('extraGroupedRules creates isolated gallery tag equal rules for hidden tags only', () async {
    final _TestLocalTagService service = _TestLocalTagService();
    await service.addOrUpdateTag(
      tagData: const TagData(namespace: 'female', key: 'glasses'),
      watched: true,
      hidden: false,
    );
    await service.addOrUpdateTag(
      tagData: const TagData(namespace: 'male', key: 'guro'),
      watched: false,
      hidden: true,
    );
    await service.addOrUpdateTag(
      tagData: const TagData(namespace: 'other', key: 'ai generated'),
      watched: false,
      hidden: true,
    );

    expect(service.target, LocalBlockTargetEnum.gallery);
    final Map<String, List<LocalBlockRule>> rules = service.extraGroupedRules;
    expect(rules.length, 2);
    expect(rules['localHiddenTag::male:guro']?.single.attribute, LocalBlockAttributeEnum.tag);
    expect(rules['localHiddenTag::male:guro']?.single.pattern, LocalBlockPatternEnum.equal);
    expect(rules['localHiddenTag::male:guro']?.single.expression, 'male:guro');
    expect(rules['localHiddenTag::other:ai generated']?.single.expression, 'other:ai generated');

    await service.updateEnable(false);
    expect(service.extraGroupedRules, isEmpty);
    expect(service.getLocalTagByTagData(const TagData(namespace: 'female', key: 'glasses')), isNull);
  });

  test('buildQueryChunks splits watched tags by maxTagsPerQuery and maxQueryLength', () {
    expect(LocalTagService.buildQueryChunks(const []), isEmpty);

    final List<WatchedTag> tags = [
      WatchedTag(
        tagId: 1,
        tagData: const TagData(namespace: 'artist', key: 'alpha'),
        watched: true,
        hidden: false,
        weight: 10,
      ),
      WatchedTag(
        tagId: 2,
        tagData: const TagData(namespace: '', key: 'standalone'),
        watched: true,
        hidden: false,
        weight: 10,
      ),
      WatchedTag(
        tagId: 3,
        tagData: const TagData(namespace: 'female', key: 'very_long_tag_name_for_splitting'),
        watched: true,
        hidden: false,
        weight: 10,
      ),
    ];

    final singleChunk = LocalTagService.buildQueryChunks(tags);
    expect(singleChunk.length, 1);
    expect(singleChunk.first.query, '~artist:"alpha\$" ~"standalone\$" ~female:"very_long_tag_name_for_splitting\$"');

    final countSplit = LocalTagService.buildQueryChunks(tags, maxTagsPerQuery: 2);
    expect(countSplit.length, 2);
    expect(countSplit[0].tags.length, 2);
    expect(countSplit[1].tags.length, 1);

    final lengthSplit = LocalTagService.buildQueryChunks(tags, maxQueryLength: 35);
    expect(lengthSplit.length, 2);
    expect(lengthSplit[0].query.length, lessThanOrEqualTo(35));
    expect(lengthSplit[1].tags.length, 1);
  });

  test('parseRawTagInput parses comma-separated tags and deduplicates', () {
    final List<TagData> parsed = LocalTagService.parseRawTagInput(
      ' artist:foo , female:"big breasts", artist:foo, invalid_segment, :nokey, empty:, ',
    );

    expect(parsed.length, 2);
    expect(parsed[0].namespace, 'artist');
    expect(parsed[0].key, 'foo');
    expect(parsed[1].namespace, 'female');
    expect(parsed[1].key, 'big breasts');
  });

  test('applyTagColor applies custom, tagSet default, watched, and hidden colors', () {
    final GalleryTag watchedDefault = GalleryTag(tagData: const TagData(namespace: 'artist', key: 'a'));
    LocalTagService.applyTagColor(
      watchedDefault,
      (
        tagSetBackGroundColor: null,
        tag: WatchedTag(
          tagId: 1,
          tagData: const TagData(namespace: 'artist', key: 'a'),
          watched: true,
          hidden: false,
          weight: 10,
        ),
      ),
    );
    expect(watchedDefault.backgroundColor, UIConfig.ehWatchedTagDefaultBackGroundColor);
    expect(watchedDefault.color, const Color(0xFFF1F1F1));

    final GalleryTag hiddenDefault = GalleryTag(tagData: const TagData(namespace: 'male', key: 'b'));
    LocalTagService.applyTagColor(
      hiddenDefault,
      (
        tagSetBackGroundColor: null,
        tag: WatchedTag(
          tagId: 2,
          tagData: const TagData(namespace: 'male', key: 'b'),
          watched: false,
          hidden: true,
          weight: 10,
        ),
      ),
    );
    expect(hiddenDefault.backgroundColor, UIConfig.ehHiddenTagDefaultBackGroundColor);

    final GalleryTag lightCustom = GalleryTag(tagData: const TagData(namespace: 'female', key: 'c'));
    LocalTagService.applyTagColor(
      lightCustom,
      (
        tagSetBackGroundColor: const Color(0xFFDDE500),
        tag: WatchedTag(
          tagId: 3,
          tagData: const TagData(namespace: 'female', key: 'c'),
          watched: true,
          hidden: false,
          weight: 10,
        ),
      ),
    );
    expect(lightCustom.backgroundColor, const Color(0xFFDDE500));
    expect(lightCustom.color, const Color.fromRGBO(9, 9, 9, 1));
  });
}
