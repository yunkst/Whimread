/// 回归：headless 目录刷新串书——迟到的 onLoadStop 放行了下一本的等待
///
/// 现象：HeadlessWebViewRuntime 的 WebView 在多本小说间复用。上一本 A 的
/// 页面加载超时后被放弃，但 WebView 仍在加载；下一本 B 刚开始等待，
/// A 迟到的 onLoadStop(A) 就把 B 的等待提前放行，目录脚本跑在 A 的页面上，
/// 结果却按 B 的 URL 落库 → B 的目录是 A 的章节。
///
/// WebViewPageLoader 之前对 onLoadStop 完全不校验 URL（事件里的 uri 只打日志）。
///
/// 运行（仓库根目录）：
///   flutter test test/bug/webview_page_loader_stale_stop_test.dart
library;

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/services/headless_webview_errors.dart';
import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/services/webview_page_loader.dart';

const _urlA = 'https://example.com/book/a/';
const _urlB = 'https://example.com/book/b/';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    LoggerService.resetForTesting();
    addTearDown(LoggerService.resetForTesting);
  });

  group('迟到的 onLoadStop 不得放行本次加载', () {
    test('上一本（已超时放弃）的 onLoadStop 不能完成下一本的等待', () async {
      final loader = WebViewPageLoader();

      // A：始终等不到 onLoadStop → 超时放弃（WebView 仍在加载 A）
      final first = await loader.loadPage(
        controller: null,
        url: _urlA,
        timeout: const Duration(milliseconds: 40),
        domStabilizeDelay: Duration.zero,
        throwOnTimeout: false,
        triggerLoad: (_) async {},
      );
      expect(first, PageLoadOutcome.timeout);

      // B：刚发起加载，A 迟到的 onLoadStop 就到了；B 自己的完成事件不来
      final second = await loader.loadPage(
        controller: null,
        url: _urlB,
        timeout: const Duration(milliseconds: 120),
        domStabilizeDelay: Duration.zero,
        throwOnTimeout: false,
        triggerLoad: (_) async {
          await Future<void>.delayed(Duration.zero);
          loader.notifyLoadStop(WebUri(_urlA));
        },
      );

      expect(second, PageLoadOutcome.timeout,
          reason: 'A 的迟到事件被误当作 B 加载完成，脚本会跑在 A 的页面上');
    });

    test('上一本正常完成后补发的 onLoadStop 同样不能放行下一本', () async {
      final loader = WebViewPageLoader();

      await loader.loadPage(
        controller: null,
        url: _urlA,
        domStabilizeDelay: Duration.zero,
        triggerLoad: (_) async {
          await Future<void>.delayed(Duration.zero);
          loader.notifyLoadStop(WebUri(_urlA));
        },
      );

      final outcome = await loader.loadPage(
        controller: null,
        url: _urlB,
        timeout: const Duration(milliseconds: 80),
        domStabilizeDelay: Duration.zero,
        throwOnTimeout: false,
        triggerLoad: (_) async {
          await Future<void>.delayed(Duration.zero);
          loader.notifyLoadStop(WebUri(_urlA));
        },
      );

      expect(outcome, PageLoadOutcome.timeout,
          reason: 'A 的事件不属于 B，B 自己的事件到来前不得结束');
    });

    test('WebView 初始 about:blank 的 onLoadStop 不能放行 http 页面加载', () async {
      final loader = WebViewPageLoader();

      final outcome = await loader.loadPage(
        controller: null,
        url: _urlB,
        timeout: const Duration(milliseconds: 80),
        domStabilizeDelay: Duration.zero,
        throwOnTimeout: false,
        triggerLoad: (_) async {
          await Future<void>.delayed(Duration.zero);
          loader.notifyLoadStop(WebUri('about:blank'));
        },
      );

      expect(outcome, PageLoadOutcome.timeout);
    });

    test('迟到事件被忽略后按超时处理（throwOnTimeout=true 抛异常）', () async {
      final loader = WebViewPageLoader();

      await loader.loadPage(
        controller: null,
        url: _urlA,
        timeout: const Duration(milliseconds: 40),
        domStabilizeDelay: Duration.zero,
        throwOnTimeout: false,
        triggerLoad: (_) async {},
      );

      await expectLater(
        loader.loadPage(
          controller: null,
          url: _urlB,
          timeout: const Duration(milliseconds: 60),
          domStabilizeDelay: Duration.zero,
          throwOnTimeout: true,
          triggerLoad: (_) async {
            await Future<void>.delayed(Duration.zero);
            loader.notifyLoadStop(WebUri(_urlA));
          },
        ),
        throwsA(isA<PageLoadFailedException>()),
      );
    });
  });

  group('正常加载不受影响', () {
    test('重定向后的最终 URL 放行', () async {
      final loader = WebViewPageLoader();

      final outcome = await loader.loadPage(
        controller: null,
        url: _urlB,
        domStabilizeDelay: Duration.zero,
        triggerLoad: (_) async {
          await Future<void>.delayed(Duration.zero);
          loader.notifyLoadStop(
              WebUri('https://www.example.com/book/b/index.html'));
        },
      );

      expect(outcome, PageLoadOutcome.loaded);
    });

    test('同一 URL 再次加载仍接受它自己的 onLoadStop', () async {
      final loader = WebViewPageLoader();

      for (var i = 0; i < 2; i++) {
        final outcome = await loader.loadPage(
          controller: null,
          url: _urlA,
          domStabilizeDelay: Duration.zero,
          triggerLoad: (_) async {
            await Future<void>.delayed(Duration.zero);
            loader.notifyLoadStop(WebUri(_urlA));
          },
        );
        expect(outcome, PageLoadOutcome.loaded, reason: '第 ${i + 1} 次加载');
      }
    });

    test('带重定向的页面第二次抓取：上次落到的最终地址不算别的文档', () async {
      final loader = WebViewPageLoader();
      const finalUrl = 'https://www.example.com/book/a/index.html';

      Future<PageLoadOutcome> loadA() => loader.loadPage(
            controller: null,
            url: _urlA,
            domStabilizeDelay: Duration.zero,
            triggerLoad: (_) async {
              await Future<void>.delayed(Duration.zero);
              loader.notifyLoadStop(WebUri(finalUrl));
            },
          );

      await loadA();
      expect(loader.isStaleDocumentAfterLoad(finalUrl), isFalse);

      // 第二次抓取同一请求：重定向后的最终地址必须照常放行
      await loadA();
      expect(loader.isStaleDocumentAfterLoad(finalUrl), isFalse,
          reason: '同一请求上次的最终地址不是「上一页」');

      // 但对别的请求，它仍是之前的文档
      final outcomeB = await loader.loadPage(
        controller: null,
        url: _urlB,
        timeout: const Duration(milliseconds: 60),
        domStabilizeDelay: Duration.zero,
        throwOnTimeout: false,
        triggerLoad: (_) async {
          await Future<void>.delayed(Duration.zero);
          loader.notifyLoadStop(WebUri(finalUrl));
        },
      );
      expect(outcomeB, PageLoadOutcome.timeout);
      expect(loader.isStaleDocumentAfterLoad(finalUrl), isTrue);
    });

    test('事件不带 URL（未知来源）时保持原有放行语义', () async {
      final loader = WebViewPageLoader();

      await loader.loadPage(
        controller: null,
        url: _urlA,
        domStabilizeDelay: Duration.zero,
        triggerLoad: (_) async {
          await Future<void>.delayed(Duration.zero);
          loader.notifyLoadStop(WebUri(_urlA));
        },
      );

      final outcome = await loader.loadPage(
        controller: null,
        url: _urlB,
        domStabilizeDelay: Duration.zero,
        triggerLoad: (_) async {
          await Future<void>.delayed(Duration.zero);
          loader.notifyLoadStop(null);
        },
      );

      expect(outcome, PageLoadOutcome.loaded, reason: '无 URL 的事件无法证明迟到，保持放行');
    });
  });

  group('isStaleDocument', () {
    test('文档仍是上一本 → 判定迟到', () {
      expect(
        WebViewPageLoader.isStaleDocument(
          currentDocumentUrl: _urlA,
          previousDocumentUrl: _urlA,
          requestedUrl: _urlB,
        ),
        isTrue,
      );
    });

    test('文档已是请求页（含机械变体/重定向）→ 不判定迟到', () {
      expect(
        WebViewPageLoader.isStaleDocument(
          currentDocumentUrl: 'http://example.com/book/b',
          previousDocumentUrl: _urlA,
          requestedUrl: _urlB,
        ),
        isFalse,
      );
      expect(
        WebViewPageLoader.isStaleDocument(
          currentDocumentUrl: 'https://example.com/book/b/index.html',
          previousDocumentUrl: _urlA,
          requestedUrl: _urlB,
        ),
        isFalse,
      );
    });

    test('同一 URL 重新加载 → 不判定迟到', () {
      expect(
        WebViewPageLoader.isStaleDocument(
          currentDocumentUrl: _urlA,
          previousDocumentUrl: _urlA,
          requestedUrl: _urlA,
        ),
        isFalse,
      );
    });

    test('文档地址不可知（null / about:blank）→ 不判定迟到', () {
      for (final unknown in [null, '', 'about:blank']) {
        expect(
          WebViewPageLoader.isStaleDocument(
            currentDocumentUrl: unknown,
            previousDocumentUrl: _urlA,
            requestedUrl: _urlB,
          ),
          isFalse,
          reason: '$unknown',
        );
      }
    });
  });
}
