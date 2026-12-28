/// 回归：目录串书——「当前页面地址」不能取事件跟踪状态
///
/// 现象：SPA 站点（前端路由 history.pushState）从小说 A 页跳到小说 B 页
/// 不触发 onLoadStart/onLoadStop，`webviewCurrentUrlProvider` 停在 A。
/// 点「添加小说」时脚本在 B 的 DOM 上跑，预览是 B 的目录，确认后却按 A 的
/// URL 落库 → A 的目录里混进 B 的章节。
///
/// 修复：
/// - 页面地址以 WebView 当前文档为准（location.href → getUrl() → 跟踪状态）
/// - 浏览器页接 onUpdateVisitedHistory，前端路由跳转同步地址栏状态
///
/// 运行（仓库根目录）：
///   flutter test test/bug/chapter_list_live_page_url_test.dart
library;

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/providers/webview_providers.dart';
import 'package:novel_app/services/novel_agent/scenarios/webview_js_executor.dart';
import 'package:novel_app/utils/webview_page_url.dart';

/// 假 Platform 控制器：只实现地址探测用到的两个方法。
class _FakePlatformController extends PlatformInAppWebViewController {
  _FakePlatformController({
    this.locationHref,
    this.getUrlResult,
    this.jsUnavailable = false,
  }) : super.implementation(
            const PlatformInAppWebViewControllerCreationParams(id: 'fake'));

  /// 页面自身 location.href；null 表示页面报 about:blank/空
  String? locationHref;

  /// 原生 getUrl() 的返回
  WebUri? getUrlResult;

  /// JS 求值是否抛错（页面正在跳转等）
  bool jsUnavailable;

  int jsCalls = 0;
  int getUrlCalls = 0;

  @override
  Future<CallAsyncJavaScriptResult?> callAsyncJavaScript({
    required String functionBody,
    Map<String, dynamic> arguments = const <String, dynamic>{},
    ContentWorld? contentWorld,
  }) async {
    jsCalls++;
    if (jsUnavailable) throw StateError('js unavailable');
    return CallAsyncJavaScriptResult(value: locationHref ?? '');
  }

  @override
  Future<WebUri?> getUrl() async {
    getUrlCalls++;
    return getUrlResult;
  }
}

InAppWebViewController _controller(_FakePlatformController platform) =>
    InAppWebViewController.fromPlatform(platform: platform);

void main() {
  const staleTracked = 'https://a.com/book/111';

  group('isRealPageUrl / firstRealPageUrl', () {
    test('about:blank 与空串不是真实页面地址', () {
      expect(isRealPageUrl(null), isFalse);
      expect(isRealPageUrl(''), isFalse);
      expect(isRealPageUrl('   '), isFalse);
      expect(isRealPageUrl('about:blank'), isFalse);
      expect(isRealPageUrl(' https://a.com/book/222 '), isTrue);
    });

    test('按候选顺序取第一个真实地址，全无效返回 null', () {
      expect(
        firstRealPageUrl(
            ['about:blank', null, 42, ' https://a.com/b ', 'late']),
        'https://a.com/b',
      );
      expect(firstRealPageUrl(['about:blank', null, '']), isNull);
    });
  });

  group('WebViewJsExecutor.resolvePageUrl', () {
    test('页面已由前端路由跳到 B、跟踪状态仍是 A → 取 B', () async {
      final platform = _FakePlatformController(
        locationHref: 'https://a.com/book/222',
        getUrlResult: WebUri('https://a.com/book/111'),
      );

      final url = await WebViewJsExecutor.resolvePageUrl(
        _controller(platform),
        fallback: staleTracked,
      );

      expect(url, 'https://a.com/book/222');
    });

    test('location.href 为 about:blank → 退到 getUrl()', () async {
      final platform = _FakePlatformController(
        locationHref: 'about:blank',
        getUrlResult: WebUri('https://a.com/book/222'),
      );

      expect(
        await WebViewJsExecutor.resolvePageUrl(_controller(platform)),
        'https://a.com/book/222',
      );
      expect(platform.getUrlCalls, 1);
    });

    test('JS 不可用 → 退到 getUrl()', () async {
      final platform = _FakePlatformController(
        jsUnavailable: true,
        getUrlResult: WebUri('https://a.com/book/222'),
      );

      expect(
        await WebViewJsExecutor.resolvePageUrl(_controller(platform)),
        'https://a.com/book/222',
      );
    });

    test('页面与原生都给不出真实地址 → 退到调用方兜底', () async {
      final platform = _FakePlatformController(
        locationHref: 'about:blank',
        getUrlResult: WebUri('about:blank'),
      );

      expect(
        await WebViewJsExecutor.resolvePageUrl(
          _controller(platform),
          fallback: staleTracked,
        ),
        staleTracked,
      );
      expect(
        await WebViewJsExecutor.resolvePageUrl(_controller(platform)),
        isNull,
      );
    });
  });

  group('WebViewControllerNotifier.handleUpdateVisitedHistory', () {
    test('前端路由跳转（无 onLoadStart/onLoadStop）同步地址栏状态', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(webviewControllerProvider.notifier);
      container.read(webviewCurrentUrlProvider.notifier).state = staleTracked;

      notifier.handleUpdateVisitedHistory(WebUri('https://a.com/book/222'));

      expect(
          container.read(webviewCurrentUrlProvider), 'https://a.com/book/222');
    });

    test('about:blank 不覆盖已有效的页面地址', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(webviewControllerProvider.notifier);
      container.read(webviewCurrentUrlProvider.notifier).state = staleTracked;

      notifier.handleUpdateVisitedHistory(WebUri('about:blank'));
      notifier.handleUpdateVisitedHistory(null);

      expect(container.read(webviewCurrentUrlProvider), staleTracked);
    });
  });
}
