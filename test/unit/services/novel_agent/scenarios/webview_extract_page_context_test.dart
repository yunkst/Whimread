import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/services/novel_agent/scenarios/webview_extract_page_context.dart';

void main() {
  test('导航提交实际 URL 并推进 generation', () {
    final context = WebViewExtractPageContext('https://example.com/start');
    expect(context.generation, 0);

    expect(
        context.commitNavigation(
            'https://example.com/start', 'https://example.com/final'),
        'https://example.com/final');
    expect(context.url, 'https://example.com/final');
    expect(context.generation, 1);

    context.observeUrl('https://example.com/next');
    expect(context.url, 'https://example.com/next');
    expect(context.generation, 1, reason: '读取实际 URL 不是新的导航提交');
  });

  test('about:blank 不覆盖 initialData 的有效 baseUrl', () {
    final context = WebViewExtractPageContext('https://example.com/novel/');

    expect(context.observeUrl('about:blank'), 'https://example.com/novel/');
    expect(
      context.commitNavigation('https://example.com/next', 'about:blank'),
      'https://example.com/next',
    );
  });

  test('过期导航 generation 不能覆盖新页面', () {
    final context = WebViewExtractPageContext('https://example.com/start');
    final old = context.generation;
    context.commitNavigation(
        'https://example.com/a', 'https://example.com/a-final');
    expect(
        context.commitNavigation(
            'https://example.com/old', 'https://example.com/stale',
            expectedGeneration: old),
        'https://example.com/a-final');
    expect(context.url, 'https://example.com/a-final');
    expect(context.generation, 1);
  });
}
