/// WebView 网页小说提取场景
///
/// 在用户浏览小说网站时，通过 ReAct 循环生成 JS 脚本
/// 提取小说目录和章节内容。
///
/// 本类为场景门面：对外实现 [AgentScenario] 公开契约，内部把职责
/// 组合委托给协作类：
/// - [WebViewExtractWebViewOps]：WebView 操作（Headless 同步、页面信息、
///   跳转、JS 执行、OCR 渲染、网络请求记录）；
/// - [WebViewExtractScriptSession]：脚本会话与缓存/保存校验编排
///   （RunStore、execute_js 来源与登记、save_script、prompt 注入状态机）；
/// - [WebViewExtractToolDispatcher]：executeTool 工具分发与任务阶段更新；
/// - [WebViewExtractPromptBuilder]：system prompt 组装。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/repositories/site_script_repository.dart';
import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/services/ocr_restore_service.dart';
import 'package:novel_app/utils/url_redactor.dart';

import '../agent_scenario.dart';
import 'network_request_recorder.dart';
import 'webview_extract_page_context.dart';
import 'webview_extract_prompt_builder.dart';
import 'webview_extract_script_session.dart';
import 'webview_extract_script_validator.dart';
import 'webview_extract_tool_dispatcher.dart';
import 'webview_extract_tool_schemas.dart';
import 'webview_extract_webview_ops.dart';

class WebViewExtractScenario
    with AgentScenarioCleanupMixin, AgentMemoryPatchMixin
    implements AgentScenario {
  final Ref _ref;
  final WebViewExtractPageContext _pageContext;
  late final WebViewExtractWebViewOps _webViewOps;
  late final WebViewExtractScriptSession _scriptSession;
  late final WebViewExtractToolDispatcher _dispatcher;

  WebViewExtractScenario._(
    this._ref,
    InAppWebViewController webviewController,
    String currentUrl, {
    required bool isHeadless,
    WebViewExtractPageContext? pageContext,
  }) : _pageContext = pageContext ?? WebViewExtractPageContext(currentUrl) {
    _webViewOps = WebViewExtractWebViewOps(
      controller: webviewController,
      currentUrl: _pageContext.url,
      isHeadless: isHeadless,
      pageContext: _pageContext,
    );
    _scriptSession = WebViewExtractScriptSession(
      ref: _ref,
      currentUrl: _pageContext.url,
      pageContext: _pageContext,
    );
    _dispatcher = WebViewExtractToolDispatcher(
      ref: _ref,
      currentUrl: _pageContext.url,
      pageContext: _pageContext,
      webViewOps: _webViewOps,
      scriptSession: _scriptSession,
    );
  }

  /// 普通 WebView 模式构造函数（向后兼容）
  WebViewExtractScenario(
    Ref ref,
    InAppWebViewController webviewController,
    String currentUrl,
  ) : this._(ref, webviewController, currentUrl, isHeadless: false);

  /// Headless 模式工厂构造函数
  ///
  /// 注意：Headless 模式下，_currentUrl 与 WebView 实际页面**不同步**。
  /// 第一次执行工具时会通过 [_webViewOps] 的 ensureHeadlessPageLoaded 显式同步。
  WebViewExtractScenario.headless(
    Ref ref,
    InAppWebViewController webviewController,
    String currentUrl,
  ) : this._(ref, webviewController, currentUrl, isHeadless: true);

  @override
  String get id => ScenarioIds.webviewExtract;

  @override
  String get displayName => '网页小说提取';

  /// 供 AgentScenarioFactory 在 Headless 模式下绑定到 pool（回调委托到此）。
  NetworkRequestRecorder get networkRecorder => _webViewOps.networkRecorder;

  /// 释放网络请求观察器（由 AgentScenarioFactory 在 cleanup 时调用）。
  void disposeNetworkRecorder() => _webViewOps.disposeNetworkRecorder();

  @override
  String buildSystemPrompt(AgentScenarioContext context) {
    final url = _pageContext.url;
    return WebViewExtractPromptBuilder.build(
      url: url,
      cachedMemories: cachedMemories,
    );
  }

  /// 无 tool_call 注入钩子：Agent 即将"无工具调用结束"时调用
  ///
  /// 注入状态机由 [WebViewExtractScriptSession] 持有，详见其 onNoToolCalls。
  @override
  Future<String?> onNoToolCalls(List<ChatMessage> messages) {
    return _scriptSession.onNoToolCalls(messages);
  }

  @override
  List<Map<String, dynamic>> get tools {
    final base = <Map<String, dynamic>>[
      WebViewExtractToolSchemas.getPageInfoTool,
      WebViewExtractToolSchemas.executeJsTool,
      WebViewExtractToolSchemas.navigateToTool,
      WebViewExtractToolSchemas.getCurrentUrlTool,
      WebViewExtractToolSchemas.getCachedScriptTool,
      WebViewExtractToolSchemas.saveScriptTool,
      WebViewExtractToolSchemas.listCachedScriptsTool,
      WebViewExtractToolSchemas.inspectScriptTool,
      WebViewExtractToolSchemas.getScriptLogsTool,
      patchMemoryToolDefinition,
    ];
    // 网络请求观察仅 Headless + Android 支持
    // （Headless 模式才挂 shouldInterceptRequest 回调；iOS 无 shouldInterceptRequest）
    if (_webViewOps.supportsNetworkRequests) {
      base.add(WebViewExtractToolSchemas.listNetworkRequestsTool);
    }
    return base;
  }

  /// 记忆缓存（由 AgentMemoryPatchMixin 提供，本类复用 mixin 的实现）
  @override
  Future<List<String>> getMemories() async {
    final repo = _ref.read(agentMemoryRepositoryProvider);
    return await loadMemories(repo);
  }

  @override
  Future<MemoryPatchResult> patchMemory(int? index, String newText) async {
    final repo = _ref.read(agentMemoryRepositoryProvider);
    return patchMemoryImpl(repo, index, newText);
  }

  @override
  Future<String> executeTool(
    String name,
    Map<String, dynamic> args, {
    void Function(int generatedChars)? onProgress,
    String? toolCallId,
  }) async {
    // 任意工具调用都视为 agent 在"行动"，标记供 onNoToolCalls 状态机判断
    _scriptSession.markToolCall();
    // onProgress 在本场景不使用：webview_extract 的工具均为 WebView/DB 操作，
    // 没有内部走 LLM 流式的工具。参数仅为对齐 AgentScenario 接口签名。

    LoggerService.instance.i(
      'WebViewExtractScenario 执行工具: $name',
      category: LogCategory.ai,
      tags: [
        'agent',
        'scenario',
        'webview-extract',
        UrlRedactor.domainTag(_pageContext.url),
        name
      ],
    );

    // patch_memory 由场景自行处理（复用 mixin 的统一工具执行器）
    if (name == 'patch_memory') {
      return executePatchMemoryTool(args, logTag: 'webview-extract');
    }

    return _dispatcher.executeTool(name, args);
  }

  /// 验证脚本结果并落库（可单测，绕开 WebView 平台依赖）。
  ///
  /// 静态转发入口：实现已抽到 [WebViewExtractScriptValidator.validateAndPersistScript]
  /// （结构校验 → PUA 自动检测 + OCR 验证 → 落库编排，见
  /// webview_extract_script_validator.dart）。v48 起无 ocr 参数：OCR 触发由
  /// 校验器按返回文本中的 PUA 实测决定。
  @visibleForTesting
  static Future<Map<String, dynamic>> validateAndPersistScript({
    required String domain,
    required String scriptType,
    required String scriptJs,
    required dynamic jsResult,
    required SiteScriptRepository repo,
    OcrRestoreService? restoreService,
    String? testUrl,
    String? displayName,
    int? preferredMode,
  }) {
    return WebViewExtractScriptValidator.validateAndPersistScript(
      domain: domain,
      scriptType: scriptType,
      scriptJs: scriptJs,
      jsResult: jsResult,
      repo: repo,
      restoreService: restoreService,
      testUrl: testUrl,
      displayName: displayName,
      preferredMode: preferredMode,
    );
  }
}
