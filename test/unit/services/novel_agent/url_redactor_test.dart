import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/utils/url_redactor.dart';

void main() {
  test('URL 日志移除用户信息和查询片段，保留站点与路径', () {
    expect(
      UrlRedactor.redact(
          'https://user:pass@example.com:8443/a/b?token=secret#frag'),
      'https://example.com:8443/a/b',
    );
    expect(
        UrlRedactor.redact('https://example.com/a?next=https://other.com/?k=v'),
        'https://example.com/a');
  });

  test('日志文本中的多个 URL 统一脱敏，非法值不泄露', () {
    expect(
      UrlRedactor.redactText(
          'load https://u:p@example.com/a?k=1 then http://b.test/x#y'),
      'load https://example.com/a then http://b.test/x',
    );
    expect(
        UrlRedactor.redact('not a url token=secret'), 'not a url token=secret');
  });

  test('域标签稳定且支持当前站点与子域匹配', () {
    expect(UrlRedactor.domainFromUrl('https://www.Example.com/a'),
        'www.example.com');
    expect(UrlRedactor.domainTag('https://www.example.com/a'),
        'domain:www.example.com');
    expect(
        UrlRedactor.isSameOrSubdomain('m.example.com', 'example.com'), isTrue);
    expect(UrlRedactor.isSameOrSubdomain('example.com', 'example.com'), isTrue);
    expect(UrlRedactor.isSameOrSubdomain('notexample.com', 'example.com'),
        isFalse);
    expect(
        UrlRedactor.isSameOrSubdomain('example.com.evil.test', 'example.com'),
        isFalse);
  });
}
