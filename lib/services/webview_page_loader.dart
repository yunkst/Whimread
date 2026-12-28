/// 共用的 Headless WebView 页面加载等待工具
///
/// 用 `onLoadStop` 事件驱动替代原来基于 URL 字符串轮询的加载判断。
///
/// ## 设计要点
///
/// `HeadlessInAppWebView` 支持**创建时**（构造参数）注册 `onLoadStop` 等回调，
/// 但不支持创建后动态添加。因此本工具的使用方式是：
///
/// 1. 在 `HeadlessInAppWebView` 构造时把 [onLoadStopCallback] 传入 `onLoadStop`
///    参数（常驻回调）。
/// 2. 每次 [loadPage] 调用前重置内部的 `Completer`，回调触发时完成它。
///
/// 这样既能在创建期注册回调，又能在运行期精确等待"本次"加载完成。
///
/// ## 加载完成的两层保障
///
/// 1. `onLoadStop` —— 浏览器内核触发的"页面及子资源加载完成"信号，
///    比比较 `getUrl()` 字符串可靠（不受重定向/URL 规范化影响）。
/// 2. [defaultDomStabilizeDelay] —— `onLoadStop` 后额外等待，覆盖 AJAX 动态
///    渲染的正文/列表内容。原实现固定 500ms 偏短，此处默认 1500ms。
///
/// ## 事件归属：迟到的 onLoadStop 不放行本次等待
///
/// Headless WebView 在多个请求之间复用（章节内容逐章预取、目录逐本刷新）。
/// 上一页的 onLoadStop 可能晚于它的等待结束才到——超时被放弃后仍在加载、
/// 页面自身的二次跳转、Android 创建时的隐式 about:blank——此时下一页的
/// 等待已经开始，任何 onLoadStop 都会把它放行，脚本就跑在**上一页**的
/// DOM 上，结果却记到下一页的 URL 名下（目录串书的来源之一）。
///
/// 因此等待期间按地址排除两类事件：
/// - `about:blank` / 空地址（请求的是 http(s) 页面时）
/// - 本次加载**开始前** WebView 已承载过的其他文档（请求过或上报过
///   onLoadStop 的地址），同一地址重新加载除外
///
/// 重定向到的新地址不在排除之列，正常放行。事件不带地址时无法证明迟到，
/// 保持放行；调用方可再用 [isStaleDocumentAfterLoad] 核对实际文档兜底。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../utils/novel_url_normalizer.dart';
import '../utils/webview_page_url.dart';
import 'headless_webview_errors.dart';
import 'logger_service.dart';

/// 页面加载结果
enum PageLoadOutcome {
  /// 加载成功（onLoadStop 已触发 + DOM 稳定延迟已等待）
  loaded,

  /// 加载超时（onLoadStop 未在时限内触发，未抛异常的降级模式）
  timeout,
}

class WebViewPageLoader {
  /// onLoadStop 后额外等待的 DOM 稳定时间（覆盖 AJAX 动态渲染）。
  ///
  /// 静态常量便于全局调整；调用方也可通过 [loadPage] 的 `domStabilizeDelay`
  /// 参数对单次加载覆盖。
  static const Duration defaultDomStabilizeDelay = Duration(milliseconds: 1500);

  /// onLoadStop 总等待上限。
  static const Duration defaultLoadTimeout = Duration(seconds: 30);

  /// 记住多少个最近承载过的文档地址：只需覆盖「上一页」及其跳转链。
  static const int _maxRememberedDocuments = 16;

  /// 当前等待中的加载 Completer。每次 [loadPage] 重置，[onLoadStopCallback]
  /// 触发时完成。
  Completer<void>? _loadCompleter;

  /// 当前等待归属的请求地址；无等待时为 null。
  String? _pendingUrl;

  /// WebView 承载过的文档地址（请求过的 + onLoadStop 上报过的），最近的在末尾。
  final List<String> _documents = [];

  /// 每个请求地址名下已确认过的文档地址（含重定向后的最终地址）。
  ///
  /// 同一请求再次加载时，它上次落在的地址不能被当成「别的文档」排除——
  /// 否则带重定向的页面第二次抓取会永远等不到自己的 onLoadStop。
  final Map<String, Set<String>> _documentsByRequest = {};

  /// 最近一次 [loadPage] 开始前的文档地址快照（已排除该次请求名下的地址）。
  /// 等待期间据此排除迟到事件；加载结束后供 [isStaleDocumentAfterLoad] 核对。
  Set<String> _staleDocuments = const {};

  /// 最近一次 [loadPage] 的请求地址，与 [_staleDocuments] 配套。
  String? _lastRequestedUrl;

  /// 供 `HeadlessInAppWebView` 构造时传入的 `onLoadStop` 回调（常驻）。
  ///
  /// 内部通过重置 [_loadCompleter] 实现每次 [loadPage] 的独立等待，
  /// 因此回调可常驻注册而不会误完成上一次的等待。
  void onLoadStopCallback(InAppWebViewController controller, WebUri? uri) {
    notifyLoadStop(uri);
  }

  /// 通知一次页面加载完成（onLoadStop 触发）。
  ///
  /// [onLoadStopCallback] 的内部实现，单独暴露便于在不持有 controller 的
  /// 场景（如单元测试）触发完成信号。
  @visibleForTesting
  void notifyLoadStop(WebUri? uri) {
    final url = uri?.toString();
    if (url != null) _rememberDocument(url);

    final c = _loadCompleter;
    if (c == null || c.isCompleted) return;

    if (url != null && _isStaleStop(url)) {
      LoggerService.instance.w(
        'WebViewPageLoader: 忽略迟到的 onLoadStop uri=$url（正在等待 $_pendingUrl）',
        category: LogCategory.cache,
        tags: ['headless-webview', 'page-loader', 'stale-onLoadStop'],
      );
      return;
    }

    LoggerService.instance.d(
      'WebViewPageLoader: onLoadStop uri=$url',
      category: LogCategory.cache,
      tags: ['headless-webview', 'page-loader', 'onLoadStop'],
    );
    final pending = _pendingUrl;
    if (pending != null && url != null) {
      (_documentsByRequest[pending] ??= <String>{}).add(url.trim());
    }
    c.complete();
  }

  /// 加载页面并等待 `onLoadStop`。
  ///
  /// [controller] Headless WebView 控制器（必须已绑定 [onLoadStopCallback]）。
  /// [url] 目标 URL。
  /// [domStabilizeDelay] `onLoadStop` 后额外等待（默认 [defaultDomStabilizeDelay]）。
  /// [timeout] `onLoadStop` 总等待上限（默认 [defaultLoadTimeout]）。
  /// [throwOnTimeout] 为 true 时超时抛 [PageLoadFailedException]；
  ///   为 false 时返回 [PageLoadOutcome.timeout]（向后兼容"信任 loadUrl 继续"的
  ///   旧调用方，例如章节内容获取的容错路径）。
  /// [triggerLoad] 触发页面加载的回调（默认调用 `controller.loadUrl`）。
  ///   抽出为参数便于单元测试注入（测试环境无法构造真实 controller）。
  Future<PageLoadOutcome> loadPage({
    /// Headless WebView 控制器（必须已绑定 [onLoadStopCallback]）。
    /// 可空：仅当未提供 [triggerLoad] 时（生产路径）才实际使用它来 loadUrl；
    /// 测试路径通过 [triggerLoad] 注入假加载逻辑，可传 null。
    InAppWebViewController? controller,
    required String url,
    Duration domStabilizeDelay = defaultDomStabilizeDelay,
    Duration timeout = defaultLoadTimeout,
    bool throwOnTimeout = true,

    /// 触发页面加载的回调。默认调用 `controller.loadUrl`。
    /// 抽出为参数便于单元测试注入（测试环境无法构造真实 controller）。
    /// 回调参数 [url] 为目标 URL。
    Future<void> Function(String url)? triggerLoad,
  }) async {
    // 先快照「本次加载开始前已承载过的文档」，再把本次请求地址记入历史。
    // 本次请求自己名下的地址（请求地址本身、它上次重定向落到的最终地址）
    // 不能出现在自己的排除名单里。
    final ownDocuments = <String>{
      url,
      ...?_documentsByRequest[url],
    };
    _staleDocuments = {
      for (final doc in _documents)
        if (!ownDocuments
            .any((own) => NovelUrlNormalizer.looselyEquals(own, doc)))
          doc,
    };
    _lastRequestedUrl = url;
    _rememberDocument(url);
    _rememberRequest(url);

    // 关键：每次 loadPage 重置 Completer，避免上一次 onLoadStop 残留完成
    _loadCompleter = Completer<void>();
    _pendingUrl = url;
    final waiter = _loadCompleter!;

    try {
      if (triggerLoad != null) {
        await triggerLoad(url);
      } else {
        assert(controller != null,
            'controller 必须非空（未提供 triggerLoad 时用默认 loadUrl 触发）');
        await controller!.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
      }

      await waiter.future.timeout(timeout);
    } on TimeoutException {
      LoggerService.instance.w(
        'WebViewPageLoader: onLoadStop 等待超时 url=$url',
        category: LogCategory.cache,
        tags: ['headless-webview', 'page-loader', 'load-timeout'],
      );
      if (throwOnTimeout) {
        throw PageLoadFailedException(url);
      }
      return PageLoadOutcome.timeout;
    } finally {
      _loadCompleter = null;
      _pendingUrl = null;
    }

    // onLoadStop 触发后给 AJAX 动态渲染留时间
    await Future.delayed(domStabilizeDelay);
    return PageLoadOutcome.loaded;
  }

  /// 最近一次 [loadPage] 结束后核对 WebView 实际文档 [documentUrl]。
  ///
  /// 返回 true 表示文档仍是那次加载开始前就承载过的**其他**页面——放行等待
  /// 的是迟到事件（事件不带地址、无法在 [notifyLoadStop] 里按地址排除），
  /// 此时不能在其上执行脚本。文档地址不可知（null / about:blank）时不判定。
  bool isStaleDocumentAfterLoad(String? documentUrl) {
    final requested = _lastRequestedUrl;
    if (requested == null) return false;
    return _staleDocuments.any(
      (doc) => isStaleDocument(
        currentDocumentUrl: documentUrl,
        previousDocumentUrl: doc,
        requestedUrl: requested,
      ),
    );
  }

  /// 文档身份判定：[currentDocumentUrl] 与 [previousDocumentUrl] 是同一文档、
  /// 且都不是本次请求页 [requestedUrl] → 迟到。
  ///
  /// 地址比较用 [NovelUrlNormalizer.looselyEquals]（忽略协议/默认端口/尾部
  /// 斜杠/锚点），重定向后的最终地址与请求地址不等但不等于旧文档，不判迟到。
  static bool isStaleDocument({
    required String? currentDocumentUrl,
    required String? previousDocumentUrl,
    required String requestedUrl,
  }) {
    if (!isRealPageUrl(currentDocumentUrl) ||
        !isRealPageUrl(previousDocumentUrl)) {
      return false;
    }
    final current = currentDocumentUrl!;
    if (!NovelUrlNormalizer.looselyEquals(current, previousDocumentUrl!)) {
      return false;
    }
    return !NovelUrlNormalizer.looselyEquals(current, requestedUrl);
  }

  /// 等待期间收到的 onLoadStop 是否属于别的文档。
  bool _isStaleStop(String url) {
    // 请求的是 http(s) 页面时，空白文档的完成事件与本次无关
    final pending = _pendingUrl;
    if (pending != null && isRealPageUrl(pending) && !isRealPageUrl(url)) {
      return true;
    }
    return _staleDocuments.any(
      (doc) => NovelUrlNormalizer.looselyEquals(doc, url),
    );
  }

  void _rememberDocument(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    _documents.remove(trimmed);
    _documents.add(trimmed);
    if (_documents.length > _maxRememberedDocuments) {
      _documents.removeRange(0, _documents.length - _maxRememberedDocuments);
    }
  }

  /// 记住一个请求地址（最近使用在末尾），与 [_documents] 同上限——
  /// 排除名单只看最近这些文档，更早的请求映射用不上，不能无限增长。
  void _rememberRequest(String url) {
    final existing = _documentsByRequest.remove(url) ?? <String>{};
    _documentsByRequest[url] = existing;
    if (_documentsByRequest.length > _maxRememberedDocuments) {
      _documentsByRequest.remove(_documentsByRequest.keys.first);
    }
  }

  /// 重置内部状态（取消任何挂起的等待，不抛异常）。
  ///
  /// WebView 被销毁重建后文档历史随之作废，一并清空。
  void reset() {
    _loadCompleter = null;
    _pendingUrl = null;
    _documents.clear();
    _documentsByRequest.clear();
    _staleDocuments = const {};
    _lastRequestedUrl = null;
  }
}
