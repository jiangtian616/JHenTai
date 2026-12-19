import 'package:html/dom.dart' as dom;

// Dart string offsets and NSAttributedString ranges both use UTF-16 units.
final _webUrl =
    RegExp(r'''https?://[^\s<>"'，。！？；、（）【】「」]+''', caseSensitive: false);

Map<String, Object> nativeCommentText(dom.Node root,
    {required String imageLabel, required String baseUrl}) {
  final text = StringBuffer();
  final links = <Map<String, Object>>[];

  void link(int start, String target) {
    final parsed = Uri.tryParse(target.trim());
    if (target.trim().isEmpty || parsed == null) return;
    final uri = Uri.tryParse(baseUrl)?.resolveUri(parsed);
    if (uri == null ||
        !['https', 'http'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        text.length == start) return;
    links.add(
        {'start': start, 'length': text.length - start, 'url': uri.toString()});
  }

  void visit(dom.Node node, {bool insideLink = false}) {
    if (node is dom.Text) {
      final start = text.length;
      text.write(node.text);
      if (!insideLink) {
        for (final match in _webUrl.allMatches(node.text)) {
          var value = match[0]!.replaceFirst(RegExp(r'[.,;:!?]+$'), '');
          while (value.endsWith(')') &&
              '('.allMatches(value).length < ')'.allMatches(value).length) {
            value = value.substring(0, value.length - 1);
          }
          final uri = Uri.tryParse(value);
          if (uri != null && uri.host.isNotEmpty) {
            links.add({
              'start': start + match.start,
              'length': value.length,
              'url': uri.toString()
            });
          }
        }
      }
      return;
    }
    if (node is! dom.Element || node.id == 'spa') return;
    if (node.localName == 'br') {
      text.write('\n');
    } else if (node.localName == 'img') {
      text.write('[$imageLabel] ');
    } else {
      final start = text.length;
      final href = node.localName == 'a' ? node.attributes['href'] : null;
      for (final child in node.nodes) {
        visit(child, insideLink: insideLink || href != null);
      }
      if (!insideLink && href != null) link(start, href);
    }
  }

  visit(root);
  return {'text': text.toString(), if (links.isNotEmpty) 'links': links};
}
