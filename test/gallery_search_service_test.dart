import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/database/database.dart';
import 'package:jhentai/src/model/gallery.dart';
import 'package:jhentai/src/model/gallery_count.dart';
import 'package:jhentai/src/model/gallery_image.dart';
import 'package:jhentai/src/model/gallery_page.dart';
import 'package:jhentai/src/model/gallery_url.dart';
import 'package:jhentai/src/model/search_config.dart';
import 'package:jhentai/src/network/eh_request.dart';
import 'package:jhentai/src/pages/gallery/simple/gallery_page_logic.dart';
import 'package:jhentai/src/service/gallery_search_service.dart';
import 'package:jhentai/src/service/native_browse_service.dart';
import 'package:jhentai/src/setting/preference_setting.dart';
import 'package:jhentai/src/utils/eh_spider_parser.dart';
import 'package:jhentai/src/widget/loading_state_indicator.dart';

void main() {
  test('native filter highlights configured conditions without treating the search text as a filter', () {
    expect(NativeBrowseService.hasActiveFilters(SearchConfig(keyword: 'query')), isFalse);
    expect(NativeBrowseService.hasActiveFilters(SearchConfig(language: 'english')), isTrue);
    expect(NativeBrowseService.hasActiveFilters(SearchConfig(searchType: SearchType.favorite)), isFalse);
    expect(
        NativeBrowseService.hasActiveFilters(
          SearchConfig(searchType: SearchType.favorite, searchFavoriteCategoryIndex: 0),
        ),
        isTrue);
    expect(
        NativeBrowseService.hasActiveFilters(
          SearchConfig(tags: [const TagData(namespace: 'artist', key: 'example')]),
        ),
        isTrue);
  });

  test('tag searches share the saved filters and the existing inheritance defaults', () {
    final saved = SearchConfig.nonHOnly(
      keyword: 'original',
      tags: [const TagData(namespace: 'artist', key: 'example')],
      language: 'english',
      minimumRating: 4,
    );
    const keyword = 'other:"non-h imageset\$"';

    final inherited = GallerySearchService.resolve(saved, keyword: keyword, behaviour: SearchBehaviour.inheritAll);
    expect(inherited.toQueryParameters(), {
      ...saved.toQueryParameters(),
      'f_search': '$keyword artist:"example\$" language:"english"',
    });

    final partial = GallerySearchService.resolve(saved, keyword: keyword, behaviour: SearchBehaviour.inheritPartially);
    expect(partial.language, isNull);
    expect(partial.tags, hasLength(1));
    expect(partial.toQueryParameters()['f_cats'], 0);
    expect(partial.minimumRating, 4);

    final replacement = GallerySearchService.resolve(
      saved,
      keyword: keyword,
      behaviour: SearchBehaviour.inheritPartially,
      clearTagsForPartialSearch: true,
    );
    expect(replacement.tags, isEmpty);
    expect(saved.language, 'english');
    expect(saved.tags, hasLength(1));

    final fresh = GallerySearchService.resolve(saved, keyword: keyword, behaviour: SearchBehaviour.none);
    expect(fresh.toQueryParameters(), {'f_search': keyword, 'f_cats': 0});
  });

  test('a saved quick search preserves the whole filter configuration', () {
    final preset = SearchConfig(
      searchType: SearchType.favorite,
      keyword: 'saved',
      tags: [const TagData(namespace: 'artist', key: 'example')],
      language: 'japanese',
      searchFavoriteCategoryIndex: 3,
      minimumRating: 4,
      pageAtLeast: 10,
      pageAtMost: 25,
      disableFilterForTags: true,
    );
    final result = GallerySearchService.resolve(SearchConfig(), keyword: 'new', behaviour: SearchBehaviour.none, preset: preset);
    expect(result.toJson(), preset.toJson());
    expect(result.tags, preset.tags);
    expect(result.toQueryParameters()['favcat'], 3);
    result.tags!.clear();
    expect(preset.tags, hasLength(1));
  });

  test('the shared request retains the cursor, filters and image search redirect rules', () async {
    final original = ehRequest;
    final request = _SearchRequest();
    ehRequest = request;
    addTearDown(() => ehRequest = original);

    final config = SearchConfig.nonHOnly(language: 'english', minimumRating: 4, pageAtLeast: 10);
    await GallerySearchService.requestPage(config: config, nextGid: '456');
    expect(request.query, config.toQueryParameters());
    expect(request.nextGid, '456');

    await GallerySearchService.requestPage(config: config, redirectUrl: 'image-results', prevGid: '123');
    expect(request.url, 'image-results');
    expect(request.prevGid, '123');
    expect(request.query, isNull);
  });

  test('refresh and next page preserve ordering, result count and pagination state', () async {
    final logic = _GalleryPage();
    addTearDown(logic.onClose);
    final count = GalleryCount(type: GalleryCountType.accurate, count: '12');

    await logic.applyGalleryPage(
      GalleryPageInfo(galleries: [_gallery(1)], totalCount: count, prevGid: 'before', nextGid: 'after'),
      replace: true,
    );
    expect(logic.state.loadingState, LoadingState.idle);
    expect(logic.state.nextGid, 'after');
    expect(logic.state.totalCount, count);

    await logic.applyGalleryPage(GalleryPageInfo(galleries: [_gallery(2)], totalCount: count));
    expect(logic.state.galleries.map((gallery) => gallery.gid), [1, 2]);
    expect(logic.state.prevGid, 'before');
    expect(logic.state.nextGid, isNull);
    expect(logic.state.loadingState, LoadingState.noMore);

    await logic.applyGalleryPage(GalleryPageInfo(galleries: []), replace: true);
    expect(logic.state.galleries, isEmpty);
    expect(logic.state.prevGid, isNull);
    expect(logic.state.loadingState, LoadingState.noData);
    expect(logic.removeDuplicates, [false, true, false]);
  });
}

Gallery _gallery(int id) => Gallery(
      galleryUrl: GalleryUrl(isEH: true, gid: id, token: '0123456789'),
      title: 'Test gallery $id',
      category: 'Non-H',
      cover: GalleryImage(url: 'https://example.invalid/cover.jpg'),
      rating: 4,
      hasRated: false,
      publishTime: '',
      isExpunged: false,
      tags: LinkedHashMap(),
    );

class _GalleryPage extends GalleryPageLogic {
  final removeDuplicates = <bool>[];

  @override
  Future<List<Gallery>> postHandleNewGalleries(List<Gallery> galleries, {bool cleanDuplicate = true}) async {
    removeDuplicates.add(cleanDuplicate);
    return galleries;
  }
}

class _SearchRequest extends EHRequest {
  String? url;
  String? prevGid;
  String? nextGid;
  Map<String, dynamic>? query;

  @override
  Future<T> requestGalleryPage<T>({
    String? url,
    String? prevGid,
    String? nextGid,
    DateTime? seek,
    SearchConfig? searchConfig,
    required HtmlParser<T> parser,
  }) async {
    this.url = url;
    this.prevGid = prevGid;
    this.nextGid = nextGid;
    query = searchConfig?.toQueryParameters();
    expect(parser, EHSpiderParser.galleryPage2GalleryPageInfo);
    return GalleryPageInfo(galleries: []) as T;
  }
}
