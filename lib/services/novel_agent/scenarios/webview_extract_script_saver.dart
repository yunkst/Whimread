/// WebView 提取场景的 save_script 校验与落库编排协作类
///
/// 从 `WebViewExtractScriptSession` 拆出的独立职责：save_script 参数解析、
/// 目标安全性校验、RunStore 取脚本、在 test_url 上试运行、调用校验器
/// 完成结构/PUA/OCR 验证并落库。RunStore 由脚本会话注入（同一实例，
/// 保证多轮共享句柄），落库成功后通过 [onPersisted] 回调通知会话。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/services/browser_settings_service.dart';
import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/services/ocr_restore_service.dart';
import 'package:novel_app/utils/url_redactor.dart';

import '../tool_arg_parser.dart';
import 'run_store.dart';
import 'webview_extract_script_validator.dart';
import 'webview_extract_webview_ops.dart';

class WebViewExtractScriptSaver {
  WebViewExtractScriptSaver({
    required Ref ref,
    required RunStore runStore,
    required void Function() onPersisted,
  })  : _ref = ref,
        _runStore = runStore,
        _onPersisted = onPersisted;

  final Ref _ref;
  final RunStore _runStore;
  final void Function() _onPersisted;

  /// save_script：按 script_type 分次保存，落库前强制试运行验证。
  ///
  /// ## 设计（落库前强制验证）
  ///
  /// 旧逻辑：直接读 RunStore 脚本 → 校验 → 一次 upsertByDomain 写两段。
  /// 新逻辑：分次保存（scheme/agent 协议决定），每次 save_script 只存**一种**
  /// script_type，且**必须**先在 test_url 上跑通验证脚本，再调用
  /// `updateScriptPart` 落库。
  ///
  /// OCR 触发为自动检测（v48）：agent 不传 ocr 参数，校验器扫描脚本返回
  /// 文本中的 PUA 码点，检测到才走 OCR 验证，并把检测结果写入对应 ocr 列
  /// （保存时实测记录，运行时不读）。
  ///
  /// 业务流程拆解：
  /// 1. agent 用 `execute_js(script=...)` 测试 → 返回 `__meta.run_id`
  /// 2. agent 用 `save_script(domain, run_id, script_type=chapter_list, test_url)`
  ///    → 后端加载 test_url → 跑脚本 → 结构校验 → （检测到 PUA 时）OCR 验证 →
  ///    `updateScriptPart(domain, script_type=chapter_list, ...)` 落库
  /// 3. 同理 chapter_content 走第二步
  /// 4. list 与 content 的 ocr 各自按返回文本实测，落到 site_scripts 对应列
  ///    （chapter_list_ocr / chapter_content_ocr），互不覆盖
  ///
  /// ## 执行流程（拆分为阶段方法）
  ///
  /// 1. 解析参数（domain/run_id/script_type/test_url）
  /// 2. RunStore.get(run_id) 取脚本
  /// 3. 复用场景 controller → loadPage(test_url) → callAsyncJavaScript(script)
  ///    （不重新 pool.acquire，否则与场景已持有的锁互锁，详见方法内注释）
  /// 4. 结构校验（按 script_type）
  /// 5. 检测到 PUA → OcrRestoreService 验证（verifyFontFamily + restorePuaInText + readableRatio）
  /// 6. 全通过 → updateScriptPart 落库；失败返回诊断 JSON
  Future<String> saveScript(
    Map<String, dynamic> args,
    WebViewExtractWebViewOps ops,
  ) async {
    // ── 阶段一：解析参数 + 目标安全性校验（错误 JSON 已构造好，直接返回）──
    final parsed = _parseSaveScriptArgs(args);
    final validationError = parsed.error ??
        _validateSaveScriptTargets(
          domain: parsed.domain,
          scriptType: parsed.scriptType,
          testUrl: parsed.testUrl,
        );
    if (validationError != null) return validationError;

    // ── 阶段二：RunStore 取脚本 ──
    final entry = _runStore.get(parsed.runId);
    if (entry == null) return _runIdNotFoundJson(parsed.runId);
    final scriptJs = entry.script;

    // 复用场景已持有的 controller（Headless 模式下即 HeadlessWebViewPool
    // acquire 出的同一实例）。**不能**再次 pool.acquire()——否则与场景已持有
    // 的排他锁互锁（30s 超时），表现为 save_script "120s 超时"。
    // execute_js 同样直接用该 controller，故两者行为/计时一致。
    // 注意也不在此处调 pool.release()——释放由场景 cleanup 钩子统一负责
    // （见 AgentScenarioFactory.build），否则会把场景已持有的锁错误释放。
    // 构造是零成本的（只存 ref + 渲染回调，OCR 模型在校验器检测到 PUA
    // 后才惰性加载），因此无条件注入，由校验器按 PUA 实测决定是否使用。
    final restoreService = _buildRestoreService(ops);
    try {
      // ── 阶段三：加载 test_url 试运行脚本（loadUrl + 轮询等待 + 执行）──
      final run = await ops.runScriptOnTestUrl(scriptJs, parsed.testUrl);
      if (run.error != null) return run.error!;

      // ── 阶段四：结构校验 + PUA 自动检测 + OCR 验证 + 落库（委托可单测的静态方法）──
      LoggerService.instance.i(
        'save_script: 开始 validateAndPersistScript domain=${parsed.domain} scriptType=${parsed.scriptType} ocr=auto',
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(parsed.testUrl),
          'save_script',
          'validate-begin'
        ],
      );
      final outcome =
          await WebViewExtractScriptValidator.validateAndPersistScript(
        domain: parsed.domain,
        scriptType: parsed.scriptType,
        scriptJs: scriptJs,
        jsResult: run.jsResult,
        repo: _ref.read(siteScriptRepositoryProvider),
        restoreService: restoreService,
        testUrl: parsed.testUrl, // 记录验证页 URL（bookshelf 刷新同步用它定位书架页）
        displayName: parsed.displayName,
        preferredMode:
            BrowserSettingsService.desktopModeSync ? 1 : 2, // v46 起记录创作模式
      );

      if (outcome['success'] == true) {
        _onPersisted();
      }
      return jsonEncode(outcome);
    } on TimeoutException {
      // 兜底主脚本 .timeout(120s)。OCR 渲染超时（30s）已被内部 try/catch
      // 转为 ocr_verify_timeout，不会走到这里。
      return jsonEncode({
        'success': false,
        'reason': 'test_timeout',
        'message': '主脚本在 test_url 上执行超时(>120s)',
        'suggestion': '脚本可能卡在翻页/等待，检查 setTimeout 和翻页逻辑',
      });
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        'save_script 验证异常: domain=${parsed.domain} - ${UrlRedactor.redactText(e.toString())}',
        stackTrace: stackTrace.toString(),
        category: LogCategory.ai,
        tags: [
          'agent',
          'webview-extract',
          UrlRedactor.domainTag(parsed.testUrl),
          'save_script',
          'error'
        ],
      );
      return jsonEncode({
        'success': false,
        'reason': 'internal_error',
        'message': '$e',
      });
    }
  }

  /// save_script 参数解析（阶段一）
  ///
  /// [error] 非 null 表示参数错误（错误 JSON 已构造好，其余字段无意义）。
  /// v48 起不再接收 ocr：OCR 触发由校验器按 PUA 实测自动判断；agent 若仍传
  /// ocr（旧习惯）会被 ToolArgParser 忽略，不报错。
  ({
    String? error,
    String domain,
    String runId,
    String scriptType,
    String testUrl,
    String? displayName,
  }) _parseSaveScriptArgs(Map<String, dynamic> args) {
    final parser = ToolArgParser(args);
    final (domain, e1) = parser.requireString('domain');
    final (runId, e2) = parser.requireString('run_id');
    final (scriptType, e3) = parser.requireString('script_type');
    final (testUrl, e4) = parser.requireString('test_url');
    // 可选：站点显示名（书架 Tab 优先显示，空/缺省回退 host）
    final (displayName, _) = parser.optionalString('display_name');

    for (final err in [e1, e2, e3, e4]) {
      if (err != null) {
        return (
          error: err, // 参数错误直接返回（错误 JSON 已构造好）
          domain: '',
          runId: '',
          scriptType: '',
          testUrl: '',
          displayName: null,
        );
      }
    }
    return (
      error: null,
      // 归一化为小写：site_scripts.domain 是 BINARY collation（大小写敏感），
      // 查询侧一律用 Uri.host（Dart 恒小写）——大写落库会导致后续
      // get_cached_script / onNoToolCalls 查不到并重复插行
      domain: domain.toLowerCase(),
      runId: runId,
      scriptType: scriptType,
      testUrl: testUrl,
      displayName: displayName,
    );
  }

  /// save_script 目标安全性校验（test_url / domain / script_type，阶段二）
  ///
  /// 返回 null 表示通过；否则返回错误 JSON（直接作为工具结果）。
  ///
  /// 安全校验（2026-09 审查必修项）：
  /// 1) test_url 必须是 http(s) 绝对地址 — 与 navigateTo 同强度，
  ///    防止 LLM 被提示注入后传 file:///、javascript: 等伪协议加载；
  /// 2) domain 必须是合法主机名 — 落库为 site_scripts.domain 主键，
  ///    后续 HeadlessWebView*Service 会在用户访问该域名时回放脚本，
  ///    恶意/伪造 domain 会把脚本注入到用户真实浏览的站点。
  String? _validateSaveScriptTargets({
    required String domain,
    required String scriptType,
    required String testUrl,
  }) {
    final testUri = Uri.tryParse(testUrl);
    if (testUri == null ||
        !testUri.isAbsolute ||
        (testUri.scheme != 'http' && testUri.scheme != 'https') ||
        testUri.host.isEmpty) {
      return jsonEncode({
        'error': 'INVALID_TEST_URL',
        'message': 'test_url 必须是带主机名的 http(s) 绝对地址: $testUrl',
        'suggestion': '请传入完整的站点页面 URL（包含 http/https 与主机名）',
      });
    }
    final domainPattern = RegExp(r'^[a-zA-Z0-9]([a-zA-Z0-9.\-]*[a-zA-Z0-9])?$');
    if (!domainPattern.hasMatch(domain) || !domain.contains('.')) {
      return jsonEncode({
        'error': 'INVALID_DOMAIN',
        'message': 'domain 必须是合法主机名（仅字母/数字/点/连字符）: $domain',
        'suggestion': '请传入站点真实域名，如 www.example.com',
      });
    }
    // domain 与 test_url 主机一致性：防止把 A 站脚本持久化到 B 站域名下
    final testHost = testUri.host.toLowerCase();
    final domainHost = domain.toLowerCase();
    if (testHost != domainHost && !testHost.endsWith('.$domainHost')) {
      return jsonEncode({
        'error': 'DOMAIN_MISMATCH',
        'message': 'domain($domain) 与 test_url 主机($testHost)不一致',
        'suggestion': 'domain 必须与 test_url 的主机名一致（或为其父域）',
      });
    }

    if (scriptType != 'chapter_list' &&
        scriptType != 'chapter_content' &&
        scriptType != 'bookshelf') {
      return jsonEncode({
        'error': 'invalid_script_type',
        'message': 'script_type 必须是 chapter_list、chapter_content 或 bookshelf',
        'received': scriptType,
      });
    }
    return null;
  }

  /// save_script 找不到 run_id 时的错误返回（阶段二失败出口）
  String _runIdNotFoundJson(String runId) {
    return jsonEncode({
      'success': false,
      'reason': 'run_id_not_found',
      'message': 'RunStore 中未找到 run_id（可能已被淘汰）',
      'run_id': runId,
      'store_size': _runStore.length,
      'suggestion': '用 execute_js(script=...) 重新执行脚本获取新 run_id',
    });
  }

  /// 构造 OCR 还原服务（校验器检测到 PUA 时通过 controller 渲染 PUA）。
  ///
  /// 构造零成本（只存 ref + 渲染回调，模型惰性加载），因此无条件构造，
  /// 是否使用由校验器的 PUA 自动检测决定。
  OcrRestoreService _buildRestoreService(WebViewExtractWebViewOps ops) {
    return OcrRestoreService(
      _ref,
      (cp, ff) => ops.renderPua(cp, ff),
    );
  }
}
