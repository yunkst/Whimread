/// 前端路由（history.pushState）下的页面地址 —— 目录串书根因的实证测试
///
/// 真实 Android WebView 上验证三件事：
///   1. `history.pushState` 同文档跳转**不触发** `onLoadStart` / `onLoadStop`
///      —— 只靠这两个事件维护的地址栏状态会停在上一页
///   2. `WebViewJsExecutor.resolvePageUrl` 能读到跳转后的真实地址
///   3. `onUpdateVisitedHistory` 会触发，`handleUpdateVisitedHistory` 把状态追平
///
/// 「添加小说」按当前地址落库：SPA 站点从小说 A 页跳到小说 B 页后，地址
/// 状态仍是 A，B 的目录就被写进 A 名下。
///
/// ## 运行
///   flutter test integration_test/webview_extract/pushstate_url_test.dart -d emulator-5554
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:novel_app/core/providers/webview_providers.dart';
import 'package:novel_app/services/novel_agent/scenarios/webview_js_executor.dart';

const _initialUrl = 'https://example.com/book/111/';

const _pageHtml = '''
<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="UTF-8"><title>小说A</title></head>
<body>
  <h1 class="novel-title">小说A</h1>
  <div class="chapter-list">
    <a class="chapter-link" href="/book/111/1.html">A 第一章</a>
  </div>
</body></html>
''';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('pushState 前端路由：不触发 onLoadStart/onLoadStop，真实地址需从页面读取',
      (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(webviewControllerProvider.notifier);

    var loadStarts = 0;
    var loadStops = 0;
    var historyUpdates = 0;
    final created = Completer<InAppWebViewController>();
    final firstStop = Completer<void>();

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 800,
          height: 600,
          child: InAppWebView(
            initialData: InAppWebViewInitialData(
              data: _pageHtml,
              mimeType: 'text/html',
              encoding: 'utf-8',
              baseUrl: WebUri(_initialUrl),
            ),
            initialSettings: InAppWebViewSettings(javaScriptEnabled: true),
            onWebViewCreated: (controller) {
              if (!created.isCompleted) created.complete(controller);
            },
            // 与 WebViewBrowserScreen 相同的地址跟踪接线
            onLoadStart: (controller, url) {
              loadStarts++;
              notifier.handleLoadStart(url);
            },
            onLoadStop: (controller, url) {
              loadStops++;
              notifier.handleLoadStop(url);
              if (!firstStop.isCompleted) firstStop.complete();
            },
            onUpdateVisitedHistory: (controller, url, isReload) {
              historyUpdates++;
              notifier.handleUpdateVisitedHistory(url);
            },
          ),
        ),
      ),
    );

    final controller = await created.future.timeout(const Duration(seconds: 15),
        onTimeout: () {
      throw TimeoutException('WebView 控制器初始化超时');
    });
    await tester.pump();
    await firstStop.future.timeout(const Duration(seconds: 15), onTimeout: () {
      throw TimeoutException('页面初始加载超时');
    });
    await tester.pump(const Duration(seconds: 1));

    final beforeUrl = await WebViewJsExecutor.resolvePageUrl(controller,
        fallback: container.read(webviewCurrentUrlProvider));
    final startsBefore = loadStarts;
    final stopsBefore = loadStops;
    // ignore: avoid_print
    print('PUSHSTATE before: resolved=$beforeUrl '
        'getUrl=${await controller.getUrl()} tracked=${container.read(webviewCurrentUrlProvider)} '
        'starts=$loadStarts stops=$loadStops');
    expect(beforeUrl, isNotNull, reason: '初始页面必须能解析出真实地址');

    // 模拟 SPA 前端路由：从小说 111 页面切到小说 222 页面（同文档跳转）
    final pushed = await controller.callAsyncJavaScript(
      functionBody: '''
history.pushState({}, '', '/book/222/');
document.querySelector('.novel-title').textContent = '小说B';
return location.href;
''',
    );
    await tester.pump(const Duration(seconds: 2));

    final afterUrl = await WebViewJsExecutor.resolvePageUrl(controller,
        fallback: container.read(webviewCurrentUrlProvider));
    final trackedAfter = container.read(webviewCurrentUrlProvider);
    // ignore: avoid_print
    print('PUSHSTATE after: location.href=${pushed?.value} resolved=$afterUrl '
        'getUrl=${await controller.getUrl()} tracked=$trackedAfter '
        'starts=$loadStarts stops=$loadStops historyUpdates=$historyUpdates');

    // 1) 同文档跳转不触发 onLoadStart/onLoadStop
    expect(loadStarts, startsBefore, reason: 'pushState 不应触发 onLoadStart');
    expect(loadStops, stopsBefore, reason: 'pushState 不应触发 onLoadStop');

    // 2) 页面真实地址已变，resolvePageUrl 读得到
    expect(afterUrl, isNot(endsWith('/book/111/')));
    expect(afterUrl, endsWith('/book/222/'));

    // 3) onUpdateVisitedHistory 触发，地址栏状态被追平
    expect(historyUpdates, greaterThan(0),
        reason: '前端路由跳转必须经 onUpdateVisitedHistory 通知');
    expect(trackedAfter, afterUrl);
  });
}
