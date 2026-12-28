/// WebView 提取场景的 WebView 操作协作类
///
/// 从 `WebViewExtractScenario` 抽出的独立职责：Headless 同步、页面信息读取、
/// 页面跳转、JS 执行、OCR 单字渲染与网络请求记录。持有场景的 WebView
/// controller、预期 URL、Headless 同步状态与网络请求观察器。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/services/ocr_render_js.dart';
import 'package:novel_app/utils/url_redactor.dart';

import '../tool_arg_parser.dart';
import 'network_request_recorder.dart';
import 'webview_extract_page_context.dart';
import 'webview_extract_js_diagnostics.dart';
import 'webview_extract_page_scripts.dart';
import 'webview_js_executor.dart';

class WebViewExtractWebViewOps {
  WebViewExtractWebViewOps({
    required InAppWebViewController controller,
    required String currentUrl,
    required this.isHeadless,
    WebViewExtractPageContext? pageContext,
  })  : _controller = controller,
        _pageContext = pageContext ?? WebViewExtractPageContext(currentUrl);

  final InAppWebViewController _controller;
  final WebViewExtractPageContext _pageContext;

  /// 当前已确认的实际页面 URL（不再使用构造快照）。
  String get currentUrl => _pageContext.url;
  int get generation => _pageContext.generation;

  /// 是否为 Headless 模式
  final bool isHeadless;

  /// Headless 模式下，是否已把 [currentUrl] 同步到 Headless WebView
  ///
  /// Headless WebView 是全局单例池，复用同一实例。
  /// 上次执行可能停留在任意页面（about:blank / 上次的章节 URL），
  /// 必须在第一次执行 WebView 类工具前显式 loadUrl + 等待 onLoadStop。
  bool _headlessPageSynced = false;

  /// 当前场景的网络请求观察器。
  ///
  /// 仅 Android Headless 模式下由工厂绑定到 HeadlessWebViewPool；
  /// 工具 list_network_requests 从此读取本页面的 AJAX 请求历史。
  final NetworkRequestRecorder _networkRecorder = NetworkRequestRecorder();

  NetworkRequestRecorder get networkRecorder => _networkRecorder;

  void disposeNetworkRecorder() => _networkRecorder.dispose();

  /// 网络请求观察仅 Headless + Android 支持
  /// （Headless 模式才挂 shouldInterceptRequest 回调；iOS 无 shouldInterceptRequest）
  bool get supportsNetworkRequests => isHeadless && Platform.isAndroid;

  Future<String?> _readActualUrl() async {
    try {
      return (await _controller.getUrl())?.toString();
    } catch (_) {
      return null;
    }
  }

  Future<String> readCurrentUrl() async {
    final actual = await _readActualUrl();
    return actual != null && actual.isNotEmpty
        ? _pageContext.observeUrl(actual)
        : currentUrl;
  }

  void _commitNavigation(String requestedUrl, String? actualUrl) {
    _pageContext.commitNavigation(requestedUrl, actualUrl ?? requestedUrl);
    _headlessPageSynced = true;
  }

  // ===== WebView 加载等待（统一 ensureHeadlessPageLoaded 和 navigateTo 的轮询逻辑）=====

  static const _pageLoadTimeout = Duration(seconds: 60);
  static const _pollInterval = Duration(milliseconds: 500);
  static const _domStabilizeDelay = Duration(milliseconds: 500);
  static const _headlessTrustDelay = Duration(seconds: 2);

  /// 获取当前页面信息（URL + 精简 DOM + 页面类型推断）
  ///
  /// Headless 模式下使用 [currentUrl] 作为页面 URL（Headless WebView
  /// 的 getUrl() 在某些平台上可能不准确或返回 about:blank）。
  Future<String> getPageInfo() async {
    try {
      // 始终读取 WebView 实时 URL；读取失败才回退到最近确认的页面上下文。
      final actual = await _readActualUrl();
      if (actual != null && actual.isNotEmpty) {
        _pageContext.observeUrl(actual);
      }
      final pageUrl = currentUrl;

      final domResult = await _controller.evaluateJavascript(
        source: WebViewExtractPageScripts.domSimplifyJs,
      );

      // 推断页面类型
      final pageTypeResult = await _controller.evaluateJavascript(
        source: WebViewExtractPageScripts.inferPageTypeJs,
      );
      String pageType = 'unknown';
      String? pageTitle;
      if (pageTypeResult != null && pageTypeResult is String) {
        try {
          final parsed = jsonDecode(pageTypeResult);
          pageType = parsed['pageType'] ?? 'unknown';
          pageTitle = parsed['title'] ?? '';
        } catch (_) {
          // 推断失败不影响主流程
        }
      }

      LoggerService.instance.i(
        '获取页面信息: ${UrlRedactor.redact(pageUrl)} (domLen=${(domResult ?? '').length}, pageType=$pageType, headless=$isHeadless)',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(currentUrl),
          'get_page_info'
        ],
      );
      return jsonEncode({
        'url': pageUrl,
        'pageType': pageType,
        'title': pageTitle ?? '',
        'dom': domResult ?? '',
      });
    } catch (e) {
      LoggerService.instance.w(
        'get_page_info 失败: ${UrlRedactor.redactText(e.toString())} (pageUrl=${UrlRedactor.redact(currentUrl)})',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(currentUrl),
          'get_page_info',
          'error'
        ],
      );
      return jsonEncode({
        'error': 'PAGE_NOT_READY',
        'message': '页面尚未加载完成或 WebView 未初始化',
        'raw': e.toString(),
        'suggestion': '请等待几秒后重试 get_page_info',
      });
    }
  }

  /// 确保 Headless WebView 已加载 [currentUrl]
  ///
  /// Headless WebView 是全局单例池，复用同一实例。
  /// 上次执行可能停留在任意页面，必须在第一次执行 WebView 工具前显式同步。
  ///
  /// 优化：先检查 WebView 当前 URL 是否就是 [currentUrl]，避免无效 loadUrl。
  ///
  /// 返回 `null` 表示同步成功；返回 JSON 字符串表示同步失败（作为工具错误返回给 LLM）。
  Future<String?> ensureHeadlessPageLoaded() async {
    if (_headlessPageSynced) return null;

    try {
      // 池复用：先检查 WebView 实际 URL，可能已经是 currentUrl
      final actualUrl = await _controller.getUrl();
      if (actualUrl != null && actualUrl.toString() == currentUrl) {
        await Future.delayed(_domStabilizeDelay);
        _headlessPageSynced = true;
        _pageContext.observeUrl(actualUrl.toString());
        return null;
      }

      LoggerService.instance.i(
        'Headless 模式: 同步加载 _currentUrl → ${UrlRedactor.redact(currentUrl)}',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(currentUrl),
          'headless-sync'
        ],
      );

      await _controller.loadUrl(
        urlRequest: URLRequest(url: WebUri(currentUrl)),
      );

      final loaded = await waitForUrl(
        _controller,
        currentUrl,
        timeout: _pageLoadTimeout,
      );
      final actual = await _readActualUrl();
      _commitNavigation(currentUrl, actual);
      if (loaded) {
        return null;
      }

      // 超时：Headless WebView 的 getUrl() 在某些平台可能不更新，
      // 但 loadUrl 调用本身是成功的，信任它并继续
      LoggerService.instance.w(
        'Headless 模式: URL 同步超时，信任 loadUrl 调用并继续',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(currentUrl),
          'headless-sync',
          'timeout'
        ],
      );
      await Future.delayed(_headlessTrustDelay);
      _headlessPageSynced = true;
      return null;
    } catch (e) {
      LoggerService.instance.e(
        'Headless 模式: URL 同步失败 ${UrlRedactor.redactText(e.toString())}',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(currentUrl),
          'headless-sync',
          'error'
        ],
      );
      return jsonEncode({
        'error': 'PAGE_NOT_READY',
        'message': 'Headless WebView 加载目标页面失败: $e',
        'url': currentUrl,
        'suggestion': '请稍后重试 get_page_info',
      });
    }
  }

  /// 页面级 URL 相等：按 scheme + host + path 归一化比较。
  ///
  /// 整串相等在站点常见重定向下永不成立（http→https、补尾斜杠、附加
  /// query、WebUri.toString 的规范化），会让 [navigateTo] 误报
  /// NAVIGATE_TIMEOUT、headless 同步白等一轮超时。query/fragment 不参与
  /// 比较——同页不同锚点对「是否在目标页」是同一答案。
  static bool _samePageUrl(String a, String b) {
    if (a == b) return true;
    final ua = Uri.tryParse(a);
    final ub = Uri.tryParse(b);
    if (ua == null || ub == null) return false;
    String norm(Uri u) {
      final path = u.path.isEmpty ? '/' : u.path;
      return '${u.scheme.toLowerCase()}://${u.host.toLowerCase()}$path';
    }

    return norm(ua) == norm(ub);
  }

  /// 等待 [controller] 加载完成（URL 页面级匹配 [targetUrl]）
  ///
  /// 返回 `true` 表示成功等到 URL 匹配；`false` 表示超时。
  /// 比较用 [_samePageUrl] 归一化（scheme+host+path）——整串相等在站点
  /// 常见重定向下永不成立，会让等待方必然白等满超时。超时后的处理
  /// （如 Headless 模式信任 loadUrl 调用）由调用方自行判断。
  Future<bool> waitForUrl(
    InAppWebViewController controller,
    String targetUrl, {
    Duration timeout = _pageLoadTimeout,
  }) async {
    final start = DateTime.now();
    while (DateTime.now().difference(start) < timeout) {
      await Future.delayed(_pollInterval);
      try {
        final current = await controller.getUrl();
        if (current != null && _samePageUrl(current.toString(), targetUrl)) {
          await Future.delayed(_domStabilizeDelay);
          return true;
        }
        // HTTP 重定向后的实际 URL 不再是原始 target；确认已落到可解析的
        // http(s) 页面后由调用方读取并提交实际 URL，避免误报 60 秒超时。
        if (current != null) {
          final actual = Uri.tryParse(current.toString());
          if (actual != null &&
              actual.hasAuthority &&
              (actual.scheme == 'http' || actual.scheme == 'https')) {
            await Future.delayed(_domStabilizeDelay);
            return true;
          }
        }
      } catch (e) {
        // 轮询错误继续等待
        LoggerService.instance.i(
          '轮询 getUrl 失败: ${UrlRedactor.redactText(e.toString())}',
          category: LogCategory.ai,
          tags: [
            'agent',
            'webview-extract',
            UrlRedactor.domainTag(currentUrl),
            'poll_url'
          ],
        );
      }
    }
    return false;
  }

  /// 在 WebView 中执行「已解析」的 JS 脚本（使用 callAsyncJavaScript）
  ///
  /// 调用方（脚本会话）已完成 run_id/script 来源解析与参数校验；
  /// 本方法负责 {{URL}} 替换、函数体提取、执行、超时/错误映射，
  /// 成功时通过 [onSuccess] 交回脚本会话登记 RunStore 与组装响应。
  Future<String> executeScript({
    required String effectiveScript,
    required String? runId,
    required String testUrl,
    required String Function(dynamic value) onSuccess,
  }) async {
    // 将 {{URL}} 替换为 test_url 或当前页面 URL，并提取 IIFE 函数体
    final resolvedScript =
        WebViewJsExecutor.replaceUrlPlaceholder(effectiveScript, testUrl);
    final functionBody =
        WebViewJsExecutor.extractAsyncFunctionBody(resolvedScript);

    final modeLabel = runId != null
        ? 'run_id=$runId'
        : 'script(len=${effectiveScript.length})';
    LoggerService.instance.i(
      '执行 JS ($modeLabel): {{URL}} → ${UrlRedactor.redact(testUrl)} (resolvedLen=${resolvedScript.length})',
      category: LogCategory.ai,
      tags: [
        'agent',
        'webview-extract',
        UrlRedactor.domainTag(currentUrl),
        'execute_js',
        runId != null ? 'run_id' : 'script',
      ],
    );

    try {
      // ── 执行（callAsyncJavaScript，120s 超时）──
      final result = await _controller
          .callAsyncJavaScript(functionBody: functionBody)
          .timeout(const Duration(seconds: 120));

      // callAsyncJavaScript 返回 CallAsyncJavaScriptResult?
      if (result == null) {
        return jsonEncode({'result': null});
      }

      // JS Promise reject → 返回错误信息
      if (result.error != null) {
        return _jsExecutionErrorJson(
          logLabel: 'JS 执行错误',
          raw: result.error.toString(),
          script: effectiveScript,
        );
      }

      // ── 成功 → 交回脚本会话组装响应（结果平铺 + RunStore 登记）──
      return onSuccess(result.value);
    } on TimeoutException {
      LoggerService.instance.w(
        '执行 JS 超时 (>120s)',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(currentUrl),
          'execute_js',
          'timeout'
        ],
      );
      return jsonEncode({
        'error': 'JS_TIMEOUT',
        'message': '脚本执行超过 120 秒未返回',
        'script_length': effectiveScript.length,
        'suggestion':
            '检查脚本中是否有死循环、长时间 setTimeout，或在循环中加 await new Promise(r => setTimeout(r, 100)) 让出主线程',
      });
    } catch (e) {
      // Dart 层异常（如 callAsyncJavaScript 方法本身不可用）
      return _jsExecutionErrorJson(
        logLabel: '执行 JS 失败',
        raw: e.toString(),
        script: effectiveScript,
      );
    }
  }

  /// JS 执行失败的统一出口：解析错误 → 记日志 → 组错误 JSON
  String _jsExecutionErrorJson({
    required String logLabel,
    required String raw,
    required String script,
  }) {
    final errorInfo = WebViewExtractJsDiagnostics.parseJsError(raw, script);
    LoggerService.instance.w(
      '$logLabel: ${errorInfo.code} - ${UrlRedactor.redactText(errorInfo.message)}',
      category: LogCategory.ai,
      tags: [
        'agent',
        'webview-extract',
        UrlRedactor.domainTag(currentUrl),
        'execute_js',
        errorInfo.code
      ],
    );
    return jsonEncode({
      'error': errorInfo.code,
      'message': errorInfo.message,
      'raw': raw,
      'suggestion': errorInfo.suggestion,
    });
  }

  /// 让 WebView 跳转到指定 URL
  ///
  /// 场景：当前页是目录页，AI 需要提取某个章节的内容。
  /// 章节 URL 在目录页中已提取到，AI 调用本工具跳转到该 URL 后，
  /// 再调用 get_page_info / execute_js 提取正文。
  ///
  /// 等待 onLoadStop 完成才返回，确保后续工具调用看到的是新页面。
  /// 同时禁止跳转至当前页面（避免无意义重载）。
  Future<String> navigateTo(Map<String, dynamic> args) async {
    final url = args['url'] as String?;
    if (url == null || url.isEmpty) {
      return jsonEncode({
        'error': 'missing_param',
        'message': '缺少 url 参数',
        'missing': ['url'],
        'suggestion': '传入要跳转的完整 URL，例如 https://example.com/chapter/1.html',
      });
    }

    // 校验 URL 格式
    Uri? uri;
    try {
      uri = Uri.parse(url);
    } catch (e) {
      LoggerService.instance.w(
        'URL 解析失败: ${UrlRedactor.redact(url)} - ${UrlRedactor.redactText(e.toString())}',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(currentUrl),
          'navigate_to',
          'url_parse'
        ],
      );
      return jsonEncode({
        'error': 'INVALID_URL',
        'message': 'URL 格式不合法: $url',
        'suggestion': '请传入完整的 URL（包含 http/https）',
      });
    }
    if (!uri.isAbsolute || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return jsonEncode({
        'error': 'INVALID_URL',
        'message': 'URL 必须是 http(s) 绝对地址: $url',
        'suggestion': '请使用完整 URL（包含 http/https），不支持 javascript: 等伪协议',
      });
    }

    // 阻止跳转到当前页面（避免无意义重载浪费一次 HTTP 请求）。
    // 两种模式统一用 getUrl() 实际值比较：headless 不能用 currentUrl——
    // 它是构造时快照，save_script 验证等流程会把 WebView 导航到 test_url，
    // 用过期值误判「已在目标页面」会让后续工具全部跑在错误页面上
    try {
      final actualCurrentUrl = await _readActualUrl();
      if (actualCurrentUrl != null && _samePageUrl(actualCurrentUrl, url)) {
        _pageContext.observeUrl(actualCurrentUrl);
        return jsonEncode({
          'ok': true,
          'message': '已在目标页面',
          'url': url,
          'note': '当前页面已为目标 URL，未执行跳转',
        });
      }
    } catch (_) {
      // getUrl 失败不阻止跳转
    }

    try {
      LoggerService.instance.i(
        'navigate_to: 跳转 ${UrlRedactor.redact(url)} (headless=$isHeadless)',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(currentUrl),
          'navigate_to'
        ],
      );

      await _controller.loadUrl(
        urlRequest: URLRequest(url: WebUri(url)),
      );

      final loaded = await waitForUrl(_controller, url);
      final actualUrl = await _readActualUrl();
      _commitNavigation(url, actualUrl);
      final effectiveUrl = currentUrl;
      if (!loaded && !isHeadless) {
        return jsonEncode({
          'error': 'NAVIGATE_TIMEOUT',
          'message': '跳转后等待页面加载超时（60秒）',
          'target_url': url,
          'actual_url': effectiveUrl,
          'suggestion': '检查网络连接，或目标网站是否可访问',
        });
      }

      return jsonEncode({
        'ok': true,
        'url': effectiveUrl,
        'generation': generation,
        'message': '跳转成功',
      });
    } catch (e) {
      LoggerService.instance.w(
        'navigate_to 失败: ${UrlRedactor.redact(url)}, error=${UrlRedactor.redactText(e.toString())}',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(currentUrl),
          'navigate_to',
          'error'
        ],
      );
      return jsonEncode({
        'error': 'NAVIGATE_FAILED',
        'message': '跳转失败: ${e.toString()}',
        'url': url,
      });
    }
  }

  /// 查询 WebView 当前实际加载的 URL
  ///
  /// 区别于 [currentUrl]（场景构造时传入的预期 URL），本工具返回
  /// WebView 运行时的真实 URL（`getUrl()` 的返回值）。
  ///
  /// 典型用途：
  /// - 在 navigate_to 之后确认 WebView 是否真的停留在目标页面
  /// - 排查 Headless WebView 在某些平台 URL 不更新的问题
  /// - 判断 JS 脚本中的 `{{URL}}` 占位符实际会被替换成什么
  Future<String> getCurrentUrl() async {
    final expectedUrl = currentUrl;
    String? actualUrl;
    try {
      final uri = await _controller.getUrl();
      actualUrl = uri?.toString();
      if (actualUrl != null && actualUrl.isNotEmpty) {
        _pageContext.observeUrl(actualUrl);
      }
    } catch (e) {
      LoggerService.instance.w(
        'get_current_url: getUrl() 调用失败 ${UrlRedactor.redactText(e.toString())}',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(currentUrl),
          'get_current_url',
          'error'
        ],
      );
      return jsonEncode({
        'error': 'GET_URL_FAILED',
        'message': '无法读取 WebView 当前 URL: $e',
        'expected_url': expectedUrl,
        'suggestion': '可能 WebView 尚未就绪，请稍后重试 get_current_url',
      });
    }

    LoggerService.instance.i(
      'get_current_url: actual=${UrlRedactor.redact(actualUrl ?? 'null')} (expected=${UrlRedactor.redact(expectedUrl)}, headless=$isHeadless)',
      category: LogCategory.ai,
      tags: [
        'agent',
        'webview-extract',
        UrlRedactor.domainTag(currentUrl),
        'get_current_url'
      ],
    );

    // getUrl() 返回空：某些平台 Headless WebView 未加载页面时会返回 null
    if (actualUrl == null || actualUrl.isEmpty) {
      return jsonEncode({
        'url': null,
        'expected_url': expectedUrl,
        'matched': false,
        'note': 'WebView 当前未加载任何页面（getUrl 返回空）',
        'suggestion': isHeadless
            ? 'Headless WebView 可能尚未加载页面，可调用 get_page_info 触发加载'
            : '页面可能尚未初始化，请稍后重试',
      });
    }

    return jsonEncode({
      'url': actualUrl,
      'expected_url': expectedUrl,
      'matched': actualUrl == expectedUrl,
    });
  }

  /// 在场景 controller 上加载 test_url 并试运行脚本（save_script 阶段三）
  ///
  /// HeadlessWebViewPool 的 WebView 构造时**未注册 onLoadStop**，沿用
  /// [waitForUrl] 的 URL 字符串轮询等待。
  ///
  /// 返回 (error: null, jsResult: 已解码的脚本返回值)；执行失败时 error 为
  /// js_execute_failed 诊断 JSON。TimeoutException 由调用方统一映射。
  Future<({String? error, dynamic jsResult})> runScriptOnTestUrl(
    String scriptJs,
    String testUrl,
  ) async {
    // 加载 test_url（pool WebView 无 onLoadStop 注册，用 URL 轮询等待——
    // 统一走 [waitForUrl] 的页面级归一化比较，重定向站点不再必然白等满超时）
    LoggerService.instance.i(
      'save_script: loadUrl(test_url=${UrlRedactor.redact(testUrl)})',
      category: LogCategory.ai,
      tags: [
        'agent',
        'webview-extract',
        UrlRedactor.domainTag(currentUrl),
        'save_script',
        'loadurl'
      ],
    );
    final tLoad = DateTime.now();
    await _controller.loadUrl(urlRequest: URLRequest(url: WebUri(testUrl)));
    final matched =
        await waitForUrl(_controller, testUrl, timeout: _pageLoadTimeout);
    final actualUrl = await _readActualUrl();
    _commitNavigation(testUrl, actualUrl);
    final effectiveUrl = currentUrl;
    if (!matched) {
      // 超时不抛：Headless WebView getUrl 在某些平台不更新，信任 loadUrl 调用
      LoggerService.instance.w(
        'save_script: test_url 轮询等待超时，信任 loadUrl 调用 url=${UrlRedactor.redact(testUrl)}',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(currentUrl),
          'save_script',
          'page-wait-timeout',
        ],
      );
      await Future.delayed(_headlessTrustDelay);
    }
    LoggerService.instance.i(
      'save_script: loadUrl 完成 耗时=${DateTime.now().difference(tLoad).inMilliseconds}ms',
      category: LogCategory.ai,
      tags: [
        'agent',
        'webview-extract',
        UrlRedactor.domainTag(currentUrl),
        'save_script',
        'loadurl-done'
      ],
    );

    // 替换 {{URL}} → 试运行后的实际 URL（可能经过重定向）。
    final resolved =
        WebViewJsExecutor.replaceUrlPlaceholder(scriptJs, effectiveUrl);
    final functionBody = WebViewJsExecutor.extractAsyncFunctionBody(resolved);
    LoggerService.instance.i(
      'save_script: 执行提取脚本 scriptLen=${resolved.length} bodyLen=${functionBody.length}',
      category: LogCategory.ai,
      tags: [
        'agent',
        'webview-extract',
        UrlRedactor.domainTag(currentUrl),
        'save_script',
        'extract-begin'
      ],
    );
    final tExtract = DateTime.now();
    final result = await _controller
        .callAsyncJavaScript(functionBody: functionBody)
        .timeout(const Duration(seconds: 120));
    LoggerService.instance.i(
      'save_script: 提取脚本完成 耗时=${DateTime.now().difference(tExtract).inMilliseconds}ms error=${result?.error}',
      category: LogCategory.ai,
      tags: [
        'agent',
        'webview-extract',
        UrlRedactor.domainTag(currentUrl),
        'save_script',
        'extract-done'
      ],
    );
    if (result == null || result.error != null) {
      return (
        error: jsonEncode({
          'success': false,
          'reason': 'js_execute_failed',
          'diagnostic': '脚本在 test_url 上执行失败',
          'js_error': result?.error?.toString(),
          'suggestion': '检查脚本选择器是否匹配该页面，或页面是否需要等待加载',
        }),
        jsResult: null,
      );
    }
    final jsonStr = WebViewJsExecutor.stringifyJsResult(result.value);
    return (error: null, jsResult: jsonDecode(jsonStr));
  }

  /// 通过 pool controller 跑 OCR-JS（渲染单个 PUA 码点 → base64 PNG）。
  ///
  /// 复用 [buildOcrRenderJs]（系统内置 OCR-JS 模板），
  /// 返回 base64 字符串（不带 `data:image/png;base64,` 前缀）。
  ///
  /// 抛异常：[TimeoutException]（>30s）或脚本执行错误。
  Future<String> renderPua(int codepoint, String fontFamily) async {
    final js = buildOcrRenderJs(codepoint, fontFamily);
    final functionBody = WebViewJsExecutor.extractAsyncFunctionBody(js);
    final t0 = DateTime.now();
    // 关键诊断：渲染前先探测 WebView 当前 URL + 一个最简单的 JS 调用耗时
    String? preProbeUrl;
    int? preProbeMs;
    try {
      preProbeUrl = (await _controller.getUrl())?.toString();
      final tp = DateTime.now();
      await _controller
          .callAsyncJavaScript(functionBody: 'return 1;')
          .timeout(const Duration(seconds: 5));
      preProbeMs = DateTime.now().difference(tp).inMilliseconds;
    } catch (e) {
      preProbeMs = -1;
      preProbeUrl = 'probe_err: $e';
    }
    LoggerService.instance.i(
      'OCR 渲染开始 cp=0x${codepoint.toRadixString(16)} fontFamily=$fontFamily | '
      '渲染前探测: url=${UrlRedactor.redact(preProbeUrl ?? 'null')}, callAsyncJS(1)耗时=${preProbeMs}ms',
      category: LogCategory.ai,
      tags: [
        'agent',
        'webview-extract',
        UrlRedactor.domainTag(currentUrl),
        'save_script',
        'ocr-render',
        'begin'
      ],
    );
    try {
      final result = await _controller
          .callAsyncJavaScript(functionBody: functionBody)
          .timeout(const Duration(seconds: 30));
      final ms = DateTime.now().difference(t0).inMilliseconds;
      LoggerService.instance.i(
        'OCR 渲染完成 cp=0x${codepoint.toRadixString(16)} 耗时=${ms}ms '
        'error=${result?.error} valueType=${result?.value.runtimeType}',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(currentUrl),
          'save_script',
          'ocr-render',
          'end'
        ],
      );
      if (result == null || result.error != null) {
        throw Exception(
          'OCR 渲染失败 cp=0x${codepoint.toRadixString(16)}: ${result?.error}',
        );
      }
      final value = result.value;
      if (value is String) return value; // base64 字符串，原样返回
      throw Exception('OCR 渲染返回非字符串: $value');
    } on TimeoutException {
      final ms = DateTime.now().difference(t0).inMilliseconds;
      // 诊断：超时后立即测一个简单的 callAsyncJavaScript，判断 WebView 通道是否还活着
      String? probeResult;
      int? probeMs;
      try {
        final tp = DateTime.now();
        final probe = await _controller
            .callAsyncJavaScript(functionBody: 'return 1;')
            .timeout(const Duration(seconds: 5));
        probeMs = DateTime.now().difference(tp).inMilliseconds;
        probeResult = probe?.error ?? probe?.value?.toString();
      } catch (e) {
        probeMs = -1;
        probeResult = 'PROBE_FAILED: $e';
      }
      // 超时后再查一次 URL，判断页面是否被导航走了
      String? postUrl;
      try {
        postUrl = (await _controller.getUrl())?.toString();
      } catch (_) {
        postUrl = 'getUrl_failed';
      }
      LoggerService.instance.e(
        '【OCR超时诊断】cp=0x${codepoint.toRadixString(16)} 渲染耗时=${ms}ms fontFamily=$fontFamily | '
        '渲染前探测: url=${UrlRedactor.redact(preProbeUrl ?? 'null')} callAsyncJS(1)=${preProbeMs}ms | '
        '超时后探测: url=${UrlRedactor.redact(postUrl ?? 'null')} callAsyncJS(1)=${probeMs}ms → ${UrlRedactor.redactText(probeResult ?? 'null')}',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(currentUrl),
          'save_script',
          'ocr-render',
          'timeout'
        ],
      );
      rethrow;
    }
  }

  /// 列出当前 WebView 捕获的 AJAX 请求（URL / 参数 / 请求头）。
  ///
  /// 用于分析网页接口模式、辅助编写章节提取脚本。
  /// 不采集响应体；POST body 因平台限制也不采集。
  /// 页面跳转后历史自动清空。
  Future<String> listNetworkRequests(Map<String, dynamic> args) async {
    final parser = ToolArgParser(args);
    final (urlContains, urlErr) = parser.optionalString('url_contains');
    if (urlErr != null) return urlErr;
    final (method, methodErr) = parser.optionalString('method');
    if (methodErr != null) return methodErr;
    final (sinceIndex, sinceErr) = parser.optionalInt('since_index');
    if (sinceErr != null) return sinceErr;
    final (limit, limitErr) = parser.optionalInt('limit');
    if (limitErr != null) return limitErr;

    final snap = _networkRecorder.snapshot(
      urlContains: urlContains,
      method: method,
      sinceIndex: sinceIndex,
      limit: limit ?? 50,
    );
    return jsonEncode(snap);
  }
}
