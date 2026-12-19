import 'package:jhentai/src/model/gallery_url.dart';

class GalleryHistoryModel {
  GalleryUrl galleryUrl;
  String title;
  String category;
  String coverUrl;
  int pageCount;
  double rating;
  String language;
  String uploader;
  String publishTime;
  bool isExpunged;
  List<String> tags;

  GalleryHistoryModel({
    required this.galleryUrl,
    required this.title,
    required this.category,
    required this.coverUrl,
    required this.pageCount,
    required this.rating,
    required this.language,
    required this.uploader,
    required this.publishTime,
    required this.isExpunged,
    required this.tags,
  });

  Map<String, dynamic> toJson() {
    return {
      "galleryUrl": this.galleryUrl.url,
      "title": this.title,
      "category": this.category,
      "coverUrl": this.coverUrl,
      "pageCount": this.pageCount,
      "rating": this.rating,
      "language": this.language,
      "uploader": this.uploader,
      "publishTime": this.publishTime,
      "isExpunged": this.isExpunged,
      "tags": this.tags,
    };
  }

  factory GalleryHistoryModel.fromJson(Map<String, dynamic> json) {
    final rawTags = json["tags"];
    return GalleryHistoryModel(
      galleryUrl: GalleryUrl.parse(json["galleryUrl"].toString()),
      title: json["title"]?.toString() ?? '',
      category: json["category"]?.toString() ?? '',
      coverUrl: json["coverUrl"]?.toString() ?? '',
      pageCount: (json["pageCount"] as num?)?.toInt() ?? 0,
      rating: (json["rating"] as num?)?.toDouble() ?? 0.0,
      language: json["language"]?.toString() ?? '',
      uploader: json["uploader"]?.toString() ?? '',
      publishTime: json["publishTime"]?.toString() ?? '',
      isExpunged: json["isExpunged"] == true,
      tags: rawTags is List ? rawTags.where((e) => e != null).map((e) => e.toString()).toList() : <String>[],
    );
  }

  @override
  String toString() {
    return 'GalleryHistoryModel{galleryUrl: $galleryUrl, title: $title, category: $category, coverUrl: $coverUrl, pageCount: $pageCount, rating: $rating, language: $language, uploader: $uploader, publishTime: $publishTime, isExpunged: $isExpunged, tags: $tags}';
  }
}
