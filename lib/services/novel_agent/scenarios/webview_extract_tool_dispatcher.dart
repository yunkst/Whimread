/// WebView 提取场景的工具分发协作类
///
/// 从 `WebViewExtractScenario.executeTool` 拆出的分发逻辑：Headless 同步
/// 短路、提取任务阶段更新、工具 switch 路由、统一 toolEnd 与异常兜底。
/// patch_memory 由场景类复用 mixin 处理，不进入本分发器。
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:novel_app/core/providers/extraction_task_providers.dart';
import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/utils/url_redactor.dart';

import 'webview_extract_page_context.dart';
import 'webview_extract_script_session.dart';
import 'webview_extract_webview_ops.dart';

class WebViewExtractToolDispatcher {
  WebViewExtractToolDispatcher({
    required Ref ref,
    required String currentUrl,
    WebViewExtractPageContext? pageContext,
    required WebViewExtractWebViewOps webViewOps,
    required WebViewExtractScriptSession scriptSession,
  })  : _ref = ref,
        _currentUrl = currentUrl,
        _pageContext = pageContext,
        _webViewOps = webViewOps,
        _scriptSession = scriptSession;

  final Ref _ref;
  final String _currentUrl;
  final WebViewExtractPageContext? _pageContext;
  final WebViewExtractWebViewOps _webViewOps;
  final WebViewExtractScriptSession _scriptSession;

  /// 需要 Headless WebView 已就绪的工具（其余 3 个是纯数据库工具）
  static const _webviewRequiredTools = {
    'get_page_info',
    'execute_js',
    'navigate_to',
    'get_current_url',
  };

  /// 执行非 patch_memory 工具（调用方已完成工具调用标记与入口日志）
  Future<String> executeTool(String name, Map<String, dynamic> args) async {
    // Headless 模式：仅 WebView 类工具（get_page_info / execute_js / navigate_to）
    // 需要确保 Headless WebView 加载了 _currentUrl。
    // 数据库工具（get_cached_script / save_script / list_cached_scripts）不依赖 WebView。
    if (_webViewOps.isHeadless && _webviewRequiredTools.contains(name)) {
      final syncResult = await _webViewOps.ensureHeadlessPageLoaded();
      if (syncResult != null) {
        return syncResult;
      }
    }

    // 更新提取任务状态
    _updateTaskPhase(name);

    try {
      final result = await _dispatch(name, args);

      // 工具完成后更新状态
      _ref.read(extractionTaskNotifierProvider).toolEnd();

      return result;
    } catch (e, stackTrace) {
      _ref.read(extractionTaskNotifierProvider).toolEnd();

      LoggerService.instance.e(
        'WebViewExtractScenario 工具执行失败: $name, error=${UrlRedactor.redactText(e.toString())}',
        stackTrace: stackTrace.toString(),
        category: LogCategory.ai,
        tags: [
          'agent',
          'scenario',
          'webview-extract',
          UrlRedactor.domainTag(_pageContext?.url ?? _currentUrl),
          name,
          'error'
        ],
      );
      return jsonEncode({
        'error': 'execution_failed',
        'message': e.toString(),
      });
    }
  }

  Future<String> _dispatch(String name, Map<String, dynamic> args) {
    switch (name) {
      case 'get_page_info':
        return _webViewOps.getPageInfo();
      case 'execute_js':
        return _scriptSession.executeJs(args, _webViewOps);
      case 'navigate_to':
        return _webViewOps.navigateTo(args);
      case 'get_current_url':
        return _webViewOps.getCurrentUrl();
      case 'get_cached_script':
        return _scriptSession.getCachedScript(args);
      case 'save_script':
        return _scriptSession.saveScript(args, _webViewOps);
      case 'list_cached_scripts':
        return _scriptSession.listCachedScripts();
      case 'inspect_script':
        return _scriptSession.inspectScript(args);
      case 'get_script_logs':
        return _scriptSession.getScriptLogs(args);
      case 'list_network_requests':
        return _webViewOps.listNetworkRequests(args);
      default:
        return Future.value(jsonEncode({
          'error': 'unknown_tool',
          'message': '未知工具: $name',
        }));
    }
  }

  /// 根据工具名更新提取任务阶段
  void _updateTaskPhase(String toolName) {
    final notifier = _ref.read(extractionTaskNotifierProvider);
    notifier.toolStart(toolName);

    // 首次执行时，从 _currentUrl 提取域名并启动任务
    if (notifier.isIdle) {
      final domain = Uri.tryParse(_pageContext?.url ?? _currentUrl)?.host ?? '';
      if (domain.isNotEmpty) {
        notifier.start(domain);
      }
    }

    switch (toolName) {
      case 'get_page_info':
      case 'navigate_to':
        notifier.setPhase(ExtractionPhase.analyzing, toolName: toolName);
      case 'execute_js':
        notifier.setPhase(ExtractionPhase.executing, toolName: toolName);
      case 'save_script':
        notifier.setPhase(ExtractionPhase.saving, toolName: toolName);
    }
  }
}
