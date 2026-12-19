import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/model/gallery_history_model.dart';
import 'package:jhentai/src/utils/convert_util.dart';

void main() {
  test('GalleryHistoryModel.fromJson handles integer rating and nullable fields', () {
    final model = GalleryHistoryModel.fromJson({
      'galleryUrl': 'https://e-hentai.org/g/123456/abcdef1234/',
      'title': null,
      'category': 'Doujinshi',
      'coverUrl': 'https://ehgt.org/87/e2/test-1280-1798-jpg_250.jpg',
      'pageCount': 42,
      'rating': 4,
      'language': null,
      'uploader': null,
      'publishTime': null,
      'isExpunged': null,
      'tags': ['female:solo', 'malformed_tag', ':missing_ns', 'missing_key:', null],
    });

    expect(model.rating, 4.0);
    expect(model.pageCount, 42);
    expect(model.title, '');
    expect(model.uploader, '');
    expect(model.isExpunged, isFalse);

    final gallery = galleryHistoryModel2Gallery(model);
    expect(gallery.gid, 123456);
    expect(gallery.tags['female']?.single.tagData.key, 'solo');
    expect(gallery.tags.length, 1);
  });

  test('GalleryHistoryModel.fromJson tolerates null tags list', () {
    final model = GalleryHistoryModel.fromJson({
      'galleryUrl': 'https://e-hentai.org/g/654321/1234abcdef/',
      'title': 'Sample',
      'category': 'Manga',
      'coverUrl': '',
      'pageCount': null,
      'rating': null,
      'language': 'Japanese',
      'uploader': 'tester',
      'publishTime': '2026-12-10 10:00',
      'isExpunged': true,
      'tags': null,
    });

    expect(model.rating, 0.0);
    expect(model.pageCount, 0);
    expect(model.isExpunged, isTrue);
    expect(model.tags, isEmpty);
    expect(galleryHistoryModel2Gallery(model).tags, isEmpty);
  });
}
