/// WebView 提取场景的脚本会话协作类
///
/// 从 `WebViewExtractScenario` 抽出的独立职责：RunStore 句柄管理与缓存查询、
/// execute_js 来源解析与结果登记、save_script 会话入口（具体校验与落库
/// 编排委托 [WebViewExtractScriptSaver]），以及 onNoToolCalls 的提示注入
/// 状态机。跨多轮会话的状态（RunStore、是否行动过、是否已保存脚本）统一
/// 归属本对象。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:novel_app/core/providers/webview_add_novel_providers.dart';
import 'package:novel_app/core/providers/webview_providers.dart';
import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/utils/url_redactor.dart';

import '../agent_scenario.dart';
import 'run_store.dart';
import 'webview_extract_page_context.dart';
import 'webview_extract_script_db.dart';
import 'webview_extract_script_saver.dart';
import 'webview_extract_webview_ops.dart';
import 'webview_js_executor.dart';

class WebViewExtractScriptSession {
  WebViewExtractScriptSession({
    required Ref ref,
    required String currentUrl,
    WebViewExtractPageContext? pageContext,
  })  : _ref = ref,
        _pageContext = pageContext ?? WebViewExtractPageContext(currentUrl) {
    _saver = WebViewExtractScriptSaver(
      ref: _ref,
      runStore: _runStore,
      onPersisted: _markScriptSaved,
    );
  }

  final Ref _ref;
  final WebViewExtractPageContext _pageContext;
  String get _currentUrl => _pageContext.url;
  late final WebViewExtractScriptSaver _saver;

  /// 脚本执行记录内存存储（句柄机制）
  ///
  /// 每次 execute_js 成功执行后，脚本自动登记到此处并返回 run_id；
  /// save_script 通过 run_id 引用已验证脚本（零重传）；
  /// get_cached_script 从数据库加载的脚本也登记到此处，
  /// 后续 execute_js 通过 run_id 重跑（零重抄）。
  final RunStore _runStore = RunStore();

  /// 自上次 onNoToolCalls 检查以来，是否产生过工具调用
  ///
  /// 状态机核心：注入提示的前提是 agent "行动过"（产生过 tool_call）。
  /// - true（调过工具）→ 结束时检查脚本是否存在，无脚本则注入并复位
  /// - false（首次空响应 / 注入后仍无行动）→ 不注入，结束
  /// executeTool 开头置 true，onNoToolCalls 注入后复位为 false。
  bool _hadToolCallSinceLastCheck = false;

  /// 本次会话是否已成功保存脚本（save_script 成功时置 true）
  bool _scriptSavedThisSession = false;

  /// 标记 agent 已产生工具调用（executeTool 入口调用）
  void markToolCall() {
    _hadToolCallSinceLastCheck = true;
  }

  /// 无 tool_call 注入钩子：Agent 即将"无工具调用结束"时调用
  ///
  /// 注入前提：自上次检查以来 agent 必须产生过 tool_call（即"行动过"）。
  /// 一个字段 `_hadToolCallSinceLastCheck` 统一表达所有终止条件：
  /// - 首次无 tool_call（从未调过工具）→ 标记为 false → 不注入，直接结束
  /// - agent 行动过 + 脚本已存在 → 正常结束
  /// - agent 行动过 + 脚本不存在 → 注入提示，复位标记为 false
  /// - 注入后再次结束：期间有新 tool_call → 标记为 true → 重新检查；无 → 结束
  Future<String?> onNoToolCalls(List<ChatMessage> messages) async {
    // 前提：agent 自上次检查以来必须"行动过"。
    // 首次空响应、或注入后仍无新行动，都落入此分支 → 不注入。
    if (!_hadToolCallSinceLastCheck) {
      return null;
    }

    // agent 行动过了，检查脚本是否真的存在（内存标志短路，否则查库）
    final hasScript = _scriptSavedThisSession || await _hasScriptInDb();
    if (hasScript) {
      return null; // 有脚本，正常结束
    }

    // 无脚本，注入提示；复位标记，等待下一轮是否有新行动
    _hadToolCallSinceLastCheck = false;

    LoggerService.instance.i(
      'WebViewExtract 注入提示: agent 已行动但未保存脚本 (url=${UrlRedactor.redact(_currentUrl)})',
      category: LogCategory.ai,
      tags: [
        'agent',
        'webview-extract',
        UrlRedactor.domainTag(_currentUrl),
        'injection',
        'hint'
      ],
    );
    return '系统检测：本次会话中尚未保存任何提取脚本到数据库。\n'
        '请立即采取以下任一行动：\n'
        '1) 若 execute_js 已成功解析出目录/正文，调用 save_script 保存脚本；\n'
        '2) 若确实无法生成脚本，请说明具体原因（反爬、动态加载、需登录等）。';
  }

  /// 查询当前域名的 site_scripts 表是否有记录
  Future<bool> _hasScriptInDb() async {
    final domain = Uri.tryParse(_currentUrl)?.host ?? '';
    if (domain.isEmpty) return false;
    try {
      return await WebViewExtractScriptDb.hasAnyScript(_ref, domain);
    } catch (e) {
      LoggerService.instance.w(
        '查询 site_scripts 失败: $e',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(_currentUrl),
          'db_query_error'
        ],
      );
      return false;
    }
  }

  // ===== execute_js =====

  /// 在 WebView 中执行 JS 脚本（run_id / script 双模式）
  ///
  /// ## 双模式
  ///
  /// ### run_id 模式（新，推荐）
  /// - 传 `run_id` 参数，从 RunStore 加载脚本执行
  /// - `test_url` 仍可选（覆盖脚本中 {{URL}}，未传则用 _currentUrl）
  /// - 用于「重跑已有脚本」，零重抄
  ///
  /// ### script 模式（旧，兼容）
  /// - 传 `script` 参数（带 {{URL}} 占位符的 async IIFE），直接执行
  /// - 执行成功后自动登记到 RunStore 返回 run_id
  /// - 用于「探测 DOM 结构」或「新写/修改提取脚本」
  ///
  /// 执行前会：
  /// 1. 若 run_id 模式：从 RunStore 读取完整脚本
  /// 2. 若 script 模式：校验脚本包含 `{{URL}}` 占位符（防呆）
  /// 3. 将 `{{URL}}` 替换为 `test_url` 或当前页面 URL
  /// 4. 通过 callAsyncJavaScript 执行替换后的脚本（WebView 操作见 ops）
  Future<String> executeJs(
    Map<String, dynamic> args,
    WebViewExtractWebViewOps ops,
  ) async {
    // ── 阶段一：解析参数与脚本来源（run_id 优先）──
    final source = _resolveExecuteJsSource(args);
    if (source.error != null) return source.error!;
    final runId = source.runId;
    final effectiveScript = source.script!;

    // 未显式指定 test_url 时始终采用 WebView 实时页面；显式 test_url 仅覆盖
    // 本次脚本，不改写已确认的页面上下文。
    final actualUrl = await ops.readCurrentUrl();
    final testUrl = (args['test_url'] as String?) ?? actualUrl;
    return ops.executeScript(
      effectiveScript: effectiveScript,
      runId: runId,
      testUrl: testUrl,
      onSuccess: (value) => _buildExecuteJsSuccessResponse(
        runId: runId,
        effectiveScript: effectiveScript,
        testUrl: testUrl,
        value: value,
      ),
    );
  }

  /// execute_js 的脚本来源解析结果
  ///
  /// [error] 非 null 表示参数/来源校验失败（错误 JSON 已构造好，直接返回）；
  /// 否则 [script] 为生效脚本（保留 {{URL}} 占位符），[runId] 为 run_id 模式
  /// 的句柄（script 模式为 null）。
  ({String? error, String? script, String? runId}) _resolveExecuteJsSource(
    Map<String, dynamic> args,
  ) {
    final runId = args['run_id'] as String?;
    final script = args['script'] as String?;

    if (runId == null && (script == null || script.isEmpty)) {
      return (
        error: jsonEncode({
          'error': 'missing_param',
          'message': '需要 script 或 run_id 参数',
          'missing': ['script 或 run_id'],
          'suggestion': script != null && script.isEmpty
              ? 'script 参数为空字符串，请传入有效的 JS 代码，或使用 run_id 引用之前执行的脚本'
              : '请传入 script（探测/新写脚本）或 run_id（重跑已有脚本）',
        }),
        script: null,
        runId: null,
      );
    }

    if (runId != null) {
      // run_id 模式：从 RunStore 加载
      final entry = _runStore.get(runId);
      if (entry == null) {
        return (
          error: jsonEncode({
            'error': 'RUN_ID_NOT_FOUND',
            'message': '未找到 $runId（可能已被淘汰或未注册）',
            'suggestion':
                'RunStore 有容量限制（50 条 LRU 淘汰）。请重新执行 script 模式注册新 run_id',
          }),
          script: null,
          runId: null,
        );
      }
      return (error: null, script: entry.script, runId: runId);
    }

    // script 模式：校验 + 使用
    final validationError = WebViewJsExecutor.validateScript(script!);
    if (validationError != null) {
      LoggerService.instance.w(
        '脚本校验失败: ${UrlRedactor.redactText(validationError)}',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(_currentUrl),
          'execute_js',
          'validation'
        ],
      );
      return (
        error: jsonEncode({
          'error': 'SCRIPT_VALIDATION_FAILED',
          'message': '脚本校验失败',
          'validation_error': validationError,
          'suggestion': validationError,
        }),
        script: null,
        runId: null,
      );
    }
    return (error: null, script: script, runId: null);
  }

  /// execute_js 成功路径的收尾：业务字段平铺 + RunStore 登记 + __meta 组装
  String _buildExecuteJsSuccessResponse({
    required String? runId,
    required String effectiveScript,
    required String testUrl,
    required dynamic value,
  }) {
    // stringifyJsResult 总是返回 String（null → '{"result":null}'，对象 → jsonEncode）
    final resultStr = WebViewJsExecutor.stringifyJsResult(value);

    // 尝试解析为业务对象（Map），用于平铺到顶层（保持向后兼容）
    Map<String, dynamic>? businessFields;
    dynamic decoded;
    try {
      decoded = jsonDecode(resultStr);
      if (decoded is Map<String, dynamic>) {
        businessFields = decoded;
      }
    } catch (_) {
      // 非 JSON 字符串，无法平铺，原样放在 result 字段
      final preview = resultStr.length > 200
          ? '${resultStr.substring(0, 200)}...'
          : resultStr;
      LoggerService.instance.i(
        'JS 结果非 JSON: ${UrlRedactor.redactText(preview)}',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(_currentUrl),
          'execute_js',
          'non_json'
        ],
      );
    }

    // 结果摘要（截断 300 字符）用于 RunStore 记录
    final resultSummary = resultStr.length > 300
        ? '${resultStr.substring(0, 300)}...'
        : resultStr;

    // 仅在 script 模式（新脚本）下登记；run_id 模式是重跑已有记录，不重复登记
    final String storedRunId;
    if (runId != null) {
      storedRunId = runId;
    } else {
      storedRunId = _runStore.put(
        script: effectiveScript,
        success: true,
        source: RunEntrySource.execution,
        testUrl: testUrl,
        resultSummary: resultSummary,
      );
    }

    LoggerService.instance.i(
      '执行 JS 成功: $storedRunId (mode=${runId != null ? "replay" : "register"}), resultLen=${resultStr.length}',
      category: LogCategory.ai,
      tags: [
        'agent',
        'webview-extract',
        UrlRedactor.domainTag(_currentUrl),
        'execute_js'
      ],
    );

    // 返回值结构：业务字段平铺到顶层（向后兼容）+ __meta 元数据
    //
    // - 业务字段（title / chapters / pageUrl 等）平铺 → 现有测试和旧调用方零改动
    // - __meta.run_id → save_script 引用此 id 即可，无需重传脚本内容
    // - __meta.script_preview → 仅 register 模式返回（截断 200 字符），供 AI 确认
    // - __meta.mode → register（新写脚本）/ replay（重跑 run_id）
    final scriptPreview = effectiveScript.length > 200
        ? '${effectiveScript.substring(0, 200)}...'
        : effectiveScript;

    final response = <String, dynamic>{
      if (businessFields != null)
        ...businessFields
      else
        'result': decoded ?? resultStr,
      '__meta': <String, dynamic>{
        'run_id': storedRunId,
        'mode': runId != null ? 'replay' : 'register',
        'store_size': _runStore.length,
        if (runId == null) 'script_preview': scriptPreview,
      },
    };
    return jsonEncode(response);
  }

  // ===== get_cached_script =====

  /// 查询该域名是否已有缓存脚本
  ///
  /// ## 新行为（run_id 句柄）
  /// 从数据库读出脚本后自动注册到 RunStore，返回 `list_run_id` + `content_run_id`。
  /// 后续 AI 调用 `execute_js(run_id=...)` 即可重跑，**零重抄**。
  ///
  /// 业务字段（id / domain / use_count / verified）平铺到顶层，保持向后兼容。
  /// 完整脚本内容**不返回**到顶层（避免占上下文）；需要时可调 `inspect_script(run_id)`。
  ///
  /// ## v37+ 增量反馈（script_type + present/missing）
  /// save_script 改为分次落库后，Agent 需要知道**哪些脚本类型已存在、哪些缺失**，
  /// 才能精准补缺失项。本工具：
  /// - 顶层 `present` / `missing` 始终返回，列出当前域名已有/缺失的脚本类型。
  /// - 全查模式（不传 `script_type`）：`list_run_id` / `content_run_id` 始终存在，
  ///   但对应脚本**空字符串**时值为 `null`（让 Agent 明确看到 null，区分"未注册"
  ///   和"已注册"两种状态）。
  /// - 单查模式（传 `script_type`）：只校验/只注册请求的那一种，返回更精简。
  Future<String> getCachedScript(Map<String, dynamic> args) async {
    final domain = args['domain'] as String?;
    final rawScriptType = args['script_type'] as String?;
    // 仅接受 chapter_list / chapter_content / bookshelf，其它值（null/乱填）走全查兜底
    final scriptType = (rawScriptType == 'chapter_list' ||
            rawScriptType == 'chapter_content' ||
            rawScriptType == 'bookshelf')
        ? rawScriptType
        : null;
    final url = _currentUrl;

    // 提取域名
    final uri = Uri.tryParse(url);
    final effectiveDomain = domain ?? uri?.host ?? '';

    if (effectiveDomain.isEmpty) {
      return jsonEncode({
        'error': 'missing_domain',
        'message': '无法确定域名',
        'current_url': url,
        'suggestion': '当前页面 URL 无法解析出域名。请传入 domain 参数（如 "www.example.com"）',
      });
    }

    /// 查询数据库（SQL 细节见 webview_extract_script_db.dart）
    final List<Map<String, dynamic>> results;
    try {
      results =
          await WebViewExtractScriptDb.queryByDomain(_ref, effectiveDomain);
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '查询缓存脚本失败: domain=$effectiveDomain - $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(_currentUrl),
          'get_cached_script',
          'db_error'
        ],
      );
      return jsonEncode({
        'error': 'DB_QUERY_FAILED',
        'message': '查询缓存脚本数据库失败: $e',
        'domain': effectiveDomain,
        'suggestion': '数据库可能被锁或损坏，请重试 get_cached_script',
      });
    }

    if (results.isEmpty) {
      // 整域名无记录：所有类型都列在 missing
      return jsonEncode({
        'found': false,
        'domain': effectiveDomain,
        if (scriptType != null) 'script_type': scriptType,
        'present': <String>[],
        'missing': switch (scriptType) {
          'chapter_list' => <String>['chapter_list'],
          'chapter_content' => <String>['chapter_content'],
          'bookshelf' => <String>['bookshelf'],
          _ => <String>['chapter_list', 'chapter_content', 'bookshelf'],
        },
        'message':
            scriptType == null ? '该域名无缓存脚本，需要新生成提取脚本' : '该域名 $scriptType 脚本缺失',
        'suggestion': scriptType == null
            ? '请用 execute_js(script=...) 测试新脚本，测试通过后用 save_script(domain, run_id, script_type=chapter_list, test_url=...) 和 save_script(..., script_type=chapter_content, ...) 分两次落库'
            : '请用 execute_js(script=...) 测试新脚本，测试通过后用 save_script(domain, run_id, script_type=$scriptType, test_url=...) 保存',
      });
    }

    // 取最近使用的一个脚本，注册到 RunStore 并返回 run_id
    final row = results.first;
    final listJs = (row['chapter_list_js'] as String? ?? '').trim();
    final contentJs = (row['chapter_content_js'] as String? ?? '').trim();
    final bookshelfJs = (row['bookshelf_js'] as String? ?? '').trim();
    final dbId = row['id'] as String;

    final hasList = listJs.isNotEmpty;
    final hasContent = contentJs.isNotEmpty;
    final hasBookshelf = bookshelfJs.isNotEmpty;
    final present = <String>[
      if (hasList) 'chapter_list',
      if (hasContent) 'chapter_content',
      if (hasBookshelf) 'bookshelf',
    ];
    final missing = <String>[
      if (!hasList) 'chapter_list',
      if (!hasContent) 'chapter_content',
      if (!hasBookshelf) 'bookshelf',
    ];

    // 单查模式：只处理请求的那一种，未命中走 found=false 分支
    if (scriptType != null && !present.contains(scriptType)) {
      LoggerService.instance.i(
        '查询缓存脚本: domain=$effectiveDomain, type=$scriptType, missing',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(_currentUrl),
          'get_cached_script',
          'missing'
        ],
      );
      return jsonEncode({
        'found': false,
        'domain': effectiveDomain,
        'script_type': scriptType,
        'present': present,
        'missing': <String>[scriptType],
        'message': '该域名 $scriptType 脚本缺失',
        'suggestion':
            '请用 execute_js(script=...) 测试新脚本，测试通过后用 save_script(domain, run_id, script_type=$scriptType, test_url=...) 保存',
      });
    }

    // 注册到 RunStore（db_xxx 形式）
    // 单查模式：只注册请求的那一种；全查模式：注册所有非空的，空项保持 null
    final String? listRunId;
    final String? contentRunId;
    final String? bookshelfRunId;
    switch (scriptType) {
      case 'chapter_list':
        listRunId = _registerDbScript(
          scriptJs: listJs,
          hasScript: hasList,
          dbId: dbId,
          domain: effectiveDomain,
        );
        contentRunId = null;
        bookshelfRunId = null;
      case 'chapter_content':
        contentRunId = _registerDbScript(
          scriptJs: contentJs,
          hasScript: hasContent,
          dbId: dbId,
          domain: effectiveDomain,
        );
        listRunId = null;
        bookshelfRunId = null;
      case 'bookshelf':
        bookshelfRunId = _registerDbScript(
          scriptJs: bookshelfJs,
          hasScript: hasBookshelf,
          dbId: dbId,
          domain: effectiveDomain,
        );
        listRunId = null;
        contentRunId = null;
      default:
        // 全查模式：只注册非空项，空项保持 null
        listRunId = _registerDbScript(
          scriptJs: listJs,
          hasScript: hasList,
          dbId: dbId,
          domain: effectiveDomain,
        );
        contentRunId = _registerDbScript(
          scriptJs: contentJs,
          hasScript: hasContent,
          dbId: dbId,
          domain: effectiveDomain,
        );
        bookshelfRunId = _registerDbScript(
          scriptJs: bookshelfJs,
          hasScript: hasBookshelf,
          dbId: dbId,
          domain: effectiveDomain,
        );
    }

    LoggerService.instance.i(
      '查询缓存脚本: domain=$effectiveDomain, present=$present, missing=$missing, list=$listRunId, content=$contentRunId, bookshelf=$bookshelfRunId',
      category: LogCategory.ai,
      tags: [
        'agent',
        'webview-extract',
        UrlRedactor.domainTag(_currentUrl),
        'get_cached_script'
      ],
    );

    // 组装 hint，引导 Agent 补缺失项
    final hintParts = <String>[];
    if (hasList && listRunId != null) {
      hintParts.add('execute_js(run_id=$listRunId) 重跑目录脚本');
    }
    if (hasContent && contentRunId != null) {
      hintParts.add('execute_js(run_id=$contentRunId) 重跑内容脚本');
    }
    if (hasBookshelf && bookshelfRunId != null) {
      hintParts.add('execute_js(run_id=$bookshelfRunId) 重跑书架脚本');
    }
    final String message;
    if (missing.isEmpty) {
      message = '已加载缓存脚本到 RunStore。用 ${hintParts.join('，')}';
    } else {
      final missingSaveHint = missing
          .map((t) =>
              'save_script(domain, run_id, script_type=$t, test_url=...)')
          .join(' 和 ');
      message = '已加载 ${present.join('+')} 脚本到 RunStore（${hintParts.join('，')}）。'
          '${missing.join('、')} 缺失 → 生成后用 $missingSaveHint 补全';
    }

    return jsonEncode({
      // found 表示「有可用脚本可执行」，全部为空（异常数据）算作无
      'found': present.isNotEmpty,
      'domain': effectiveDomain,
      if (scriptType != null) 'script_type': scriptType,
      'present': present,
      'missing': missing,
      'id': dbId,
      'list_run_id': listRunId,
      'content_run_id': contentRunId,
      'bookshelf_run_id': bookshelfRunId,
      'use_count': row['use_count'],
      'verified': row['verified'],
      'url_pattern': row['url_pattern'],
      'sample_url': row['sample_url'],
      'message': message,
      if (missing.isNotEmpty)
        'suggestion':
            '请针对 ${missing.join('、')} 单独生成脚本并 save_script 补全；已有项 ${present.join('+')} 可直接 execute_js(run_id=...) 重跑',
    });
  }

  /// 将数据库脚本登记到 RunStore（`db_<rawId>` 句柄）。
  ///
  /// getCachedScript 原有四份逐字重复的 _runStore.put 调用
  /// （单查/全查 × list/content/bookshelf），收敛到此参数化辅助方法；
  /// [hasScript] 为 false 时不注册、返回 null（全查模式下空项保持 null）。
  String? _registerDbScript({
    required String scriptJs,
    required bool hasScript,
    required String dbId,
    required String domain,
  }) {
    if (!hasScript) return null;
    return _runStore.put(
      script: scriptJs,
      success: true,
      source: RunEntrySource.database,
      rawId: dbId,
      domain: domain,
    );
  }

  /// 通知 UI 层脚本已落库（刷新脚本列表 + 失效当前站点脚本缓存）。
  void _notifyScriptSaved() {
    _ref.read(siteScriptListProvider.notifier).refresh();
    _ref.invalidate(webviewCurrentSiteScriptProvider);
  }

  /// save_script 落库成功后的会话状态更新与 UI 通知
  void _markScriptSaved() {
    _scriptSavedThisSession = true;
    _notifyScriptSaved();
  }

  // ===== save_script =====

  /// save_script 会话入口：参数解析、test_url 试运行、校验与落库编排
  /// 委托 [WebViewExtractScriptSaver]，共享本会话的 RunStore。
  Future<String> saveScript(
    Map<String, dynamic> args,
    WebViewExtractWebViewOps ops,
  ) {
    return _saver.saveScript(args, ops);
  }

  // ===== 查询类工具 =====

  /// 列出所有已保存脚本
  Future<String> listCachedScripts() async {
    final results = await WebViewExtractScriptDb.listRecent(_ref);

    final scripts = results
        .map((row) => {
              'id': row['id'],
              'domain': row['domain'],
              'urlPattern': row['url_pattern'],
              'useCount': row['use_count'],
              'verified': row['verified'],
              'lastUsedAt': row['last_used_at'],
            })
        .toList();

    return jsonEncode({
      'count': scripts.length,
      'scripts': scripts,
    });
  }

  /// 查看 RunStore 中某条 run_id 的完整脚本内容
  ///
  /// 调试用：当 AI 需要查看/修改一段已注册的脚本（如 debug execute_js 失败、
  /// 改写缓存脚本）时，用本工具拿到完整脚本，而不是从上下文里翻历史。
  ///
  /// 注意：返回完整脚本会占用上下文，**非必要时不要调用**。
  Future<String> inspectScript(Map<String, dynamic> args) async {
    final runId = args['run_id'] as String?;
    if (runId == null || runId.isEmpty) {
      return jsonEncode({
        'error': 'missing_param',
        'message': '缺少 run_id 参数',
        'missing': ['run_id'],
        'suggestion':
            '请传入要查看的 run_id（来自 execute_js 的 __meta.run_id 或 get_cached_script 的 list_run_id/content_run_id）',
      });
    }

    final entry = _runStore.get(runId);
    if (entry == null) {
      return jsonEncode({
        'error': 'RUN_ID_NOT_FOUND',
        'message': '未找到 $runId（可能已被淘汰或未注册）',
        'store_size': _runStore.length,
        'suggestion':
            'RunStore 有容量限制（50 条 LRU 淘汰）。若是 database 来源的 id，请重新调用 get_cached_script 加载',
      });
    }

    return jsonEncode({
      'run_id': entry.runId,
      'script': entry.script,
      'success': entry.success,
      'source': entry.source.name,
      'script_length': entry.script.length,
      if (entry.testUrl != null) 'test_url': entry.testUrl,
      if (entry.resultSummary != null) 'result_summary': entry.resultSummary,
      if (entry.domain != null) 'domain': entry.domain,
    });
  }

  /// 查询爬虫运行日志（LogCategory.crawler，最近 30 条，可按成功/失败筛选）
  ///
  /// AI 在对话中用 execute_js 测试脚本时，脚本能跑通不代表真实使用也能成功。
  /// 本工具让 AI 查看 HeadlessWebView 在阅读器/FAB添加小说/获取书架等真实场景中
  /// 执行脚本时的错误、超时、空结果等日志，定位"脚本能跑通但实际抓取失败"的问题。
  ///
  /// 数据来源：所有 category=crawler 的日志（章节内容/目录/书架获取、
  /// WebView 池、脚本面板试运行、预加载抓取）。
  ///
  /// 筛选规则：
  /// - success → 带 success 标签的成功记录
  /// - failure → 级别 ≥ warning 的记录（爬虫栈中 warning/error 均代表失败或异常）
  /// - all（默认）→ 不过滤
  Future<String> getScriptLogs([Map<String, dynamic>? args]) async {
    final outcome = args?['outcome'] as String? ?? 'all';
    final domain = UrlRedactor.domainFromUrl(_currentUrl);
    final sorted = LoggerService.instance
        .getLogsByCategory(LogCategory.crawler)
        .reversed
        .where((log) {
          // 无 domain 标签的旧日志不可归属到当前站点，必须排除，避免跨站泄露。
          final taggedDomains = log.tags
              .where((tag) => tag.startsWith('domain:'))
              .map((tag) => tag.substring('domain:'.length));
          if (!taggedDomains
              .any((tag) => UrlRedactor.isSameOrSubdomain(tag, domain))) {
            return false;
          }
          switch (outcome) {
            case 'success':
              return log.tags.contains('success');
            case 'failure':
              return log.level.index >= LogLevel.warning.index;
            default:
              return true;
          }
        })
        .take(30)
        .toList();

    if (sorted.isEmpty) {
      return jsonEncode({
        'found': false,
        'outcome': outcome,
        'message': '暂无爬虫运行日志（可能尚未在阅读器中使用过，或日志已被清理）',
        'suggestion': '如果脚本刚保存，需要在阅读器中打开该网站的章节后才会产生运行日志',
      });
    }

    return jsonEncode({
      'found': true,
      'outcome': outcome,
      'count': sorted.length,
      'logs': sorted.map((log) {
        final rawMessage = log.message.length > 300
            ? '${log.message.substring(0, 300)}...'
            : log.message;
        final msg = UrlRedactor.redactText(rawMessage);
        return {
          'time': LoggerService.formatTimestamp(log.timestamp),
          'level': log.level.label,
          'message': msg,
          'tags': log.tags,
        };
      }).toList(),
    });
  }
}
