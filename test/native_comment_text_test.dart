import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart';
import 'package:jhentai/src/pages/details/comment/native_comment_text.dart';

void main() {
  Map<String, Object> parseBody(String html) =>
      nativeCommentText(parseFragment('<div>$html</div>').children.single,
          imageLabel: '图片', baseUrl: 'https://example.org/g/1/');
  test('preserves href, UTF16 ranges and standalone URLs', () {
    final body = parseBody(
        '🙂<br><a href="/target?a=1&amp;b=2"><b>点</b>这里</a> https://a.test/path。<img>');
    expect(body['text'], '🙂\n点这里 https://a.test/path。[图片] ');
    expect(body['links'], [
      {'start': 3, 'length': 3, 'url': 'https://example.org/target?a=1&b=2'},
      {'start': 7, 'length': 19, 'url': 'https://a.test/path'},
    ]);
  });
  test('ignores unsafe schemes and avoids double linking', () {
    final body = parseBody(
        '<a href="javascript:x">x</a><a href="https://a.test">https://b.test</a>');
    expect(body['links'], [
      {'start': 1, 'length': 14, 'url': 'https://a.test'}
    ]);
  });
}
