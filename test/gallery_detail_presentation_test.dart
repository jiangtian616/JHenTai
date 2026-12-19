import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:jhentai/src/database/database.dart';
import 'package:jhentai/src/model/gallery_comment.dart';
import 'package:jhentai/src/model/gallery_detail.dart';
import 'package:jhentai/src/model/gallery_image.dart';
import 'package:jhentai/src/model/gallery_tag.dart';
import 'package:jhentai/src/model/gallery_thumbnail.dart';
import 'package:jhentai/src/model/gallery_url.dart';
import 'package:jhentai/src/pages/details/detail_presentation.dart';
import 'package:jhentai/src/pages/details/details_page_logic.dart';
import 'package:jhentai/src/pages/details/native_detail_content.dart';
import 'package:jhentai/src/setting/preference_setting.dart';
import 'package:jhentai/src/widget/loading_state_indicator.dart';

const _url = GalleryUrl(isEH: true, gid: 87654, token: '0123456789');

void main() {
  test('detail renderers share the cover, reading progress and available actions', () {
    final logic = DetailsPageLogic.preview()..state.galleryUrl = _url;
    addTearDown(logic.onClose);
    final empty = GalleryDetailPresentation(logic);
    expect(empty.control(GalleryDetailAction.read).enabled, isFalse);
    expect(empty.control(GalleryDetailAction.download).enabled, isFalse);

    logic.state.galleryDetails = _detail();
    logic.state.favoriteState = LoadingState.loading;
    final presentation = GalleryDetailPresentation(logic, readIndex: 2);
    final flutter = NativeDetailContent(presentation, compact: false);
    final uikit = NativeDetailContent(
      presentation,
      compact: false,
      interactiveActions: {GalleryDetailAction.read, GalleryDetailAction.download},
      longPressActions: const {},
    );

    expect(flutter.images['cover'], same(logic.state.galleryDetails!.cover));
    expect(uikit.images['cover'], same(flutter.images['cover']));
    expect(presentation.control(GalleryDetailAction.favorite).enabled, isFalse);
    expect(_action(uikit, GalleryDetailAction.read)['title'], 'P3');
    expect(_action(uikit, GalleryDetailAction.read), _action(flutter, GalleryDetailAction.read));
    expect(_action(uikit, GalleryDetailAction.download)['enabled'], isTrue);
    expect(_action(flutter, GalleryDetailAction.download)['longPress'], isTrue);
    expect(_action(uikit, GalleryDetailAction.download)['longPress'], isFalse);
    expect(_action(uikit, GalleryDetailAction.torrent)['enabled'], isFalse);
  });

  test('detail snapshot preserves cropped thumbnails, tag queries and comment previews', () {
    final show = preferenceSetting.showComments.value;
    final utc = preferenceSetting.showUtcTime.value;
    preferenceSetting.showComments.value = true;
    preferenceSetting.showUtcTime.value = true;
    addTearDown(() {
      preferenceSetting.showComments.value = show;
      preferenceSetting.showUtcTime.value = utc;
    });

    final logic = DetailsPageLogic.preview()
      ..state.galleryUrl = _url
      ..state.galleryDetails = _detail();
    addTearDown(logic.onClose);
    final presentation = GalleryDetailPresentation(logic);
    final content = NativeDetailContent(presentation, compact: true);

    expect(content.packet['thumbs'], [
      {
        'id': 'thumb:0',
        'source': 'https://example.invalid/thumb.jpg',
        'crop': [17.0, 60.0, 85.0]
      },
    ]);
    expect(content.packet['moreThumbnails'], isTrue);
    expect(presentation.thumbnail(1), isNull);
    expect(content.searches, {
      'tag:artist:sample': 'artist:"sample\$"',
      'similar': 'title:"Example"',
      'uploader': 'uploader:"test user"',
    });
    expect(content.packet['comments'], [
      {'author': 'reader', 'text': 'first\nsecond', 'time': '2026-12-07 12:00', 'score': '+2'},
    ]);
  });

  test('cancelling a download chooser leaves the task untouched', () async {
    final logic = DetailsPageLogic.preview()
      ..state.galleryUrl = _url
      ..state.galleryDetails = _detail();
    addTearDown(logic.onClose);
    final presentation = GalleryDetailPresentation(logic);
    bool opened = false;

    await logic.handleTapDownload(choose: () async {
      opened = true;
      return null;
    });

    expect(opened, isTrue);
    expect(presentation.download, isNull);
  });
}

Map<String, Object?> _action(NativeDetailContent content, GalleryDetailAction action) =>
    (content.packet['actions'] as List<Map<String, Object?>>).firstWhere((entry) => entry['id'] == action.name);

GalleryDetail _detail() => GalleryDetail(
      galleryUrl: _url,
      rawTitle: '[Test] Example (Edition)',
      category: 'Non-H',
      cover: GalleryImage(url: 'https://example.invalid/cover.jpg'),
      pageCount: 24,
      rating: 4,
      realRating: 4.1,
      hasRated: false,
      ratingCount: 5,
      favoriteCount: 2,
      language: 'English',
      uploader: 'test user',
      publishTime: '2026-12-07 11:00',
      isExpunged: false,
      tags: LinkedHashMap.of({
        'artist': [GalleryTag(tagData: const TagData(namespace: 'artist', key: 'sample'))],
      }),
      size: '5 MiB',
      torrentCount: '1',
      torrentPageUrl: 'https://example.invalid/torrent',
      archivePageUrl: 'https://example.invalid/archive',
      comments: [
        GalleryComment(
          id: 1,
          username: 'reader',
          score: '+2',
          scoreDetails: [],
          content: html.parseFragment('<div>first<br>second</div>').children.single,
          time: '2026-12-07 12:00',
          fromMe: false,
          votedUp: false,
          votedDown: false,
        ),
      ],
      thumbnails: [
        GalleryThumbnail(
          href: 'https://example.invalid/page',
          isLarge: false,
          thumbUrl: 'https://example.invalid/thumb.jpg',
          offSet: 17,
          thumbWidth: 60,
          thumbHeight: 85,
        ),
      ],
      thumbnailsPageCount: 2,
    );
