/// WebView JS 脚本执行工具
///
/// 把 `WebViewExtractScenario` 中的核心纯函数抽出来，
/// 供场景内（ReAct 循环）和场景外（FAB「添加小说」按钮）共用。
///
/// ## 用法
///
/// ```dart
/// // 1. 校验
/// final error = WebViewJsExecutor.validateScript(script);
/// if (error != null) throw 'SCRIPT_VALIDATION_FAILED: $error';
///
/// // 2. 替换 {{URL}} 占位符
/// final resolved = script.replaceAll('{{URL}}', currentUrl);
///
/// // 3. 提取 IIFE 函数体
/// final functionBody = WebViewJsExecutor.extractAsyncFunctionBody(resolved);
///
/// // 4. 执行
/// final result = await controller.callAsyncJavaScript(
///   functionBody: functionBody,
/// ).timeout(Duration(seconds: 120));
///
/// // 5. 解析返回值
/// final jsonStr = WebViewJsExecutor.stringifyJsResult(result?.value);
/// final data = jsonDecode(jsonStr);
/// ```
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../../utils/webview_page_url.dart';

class WebViewJsExecutor {
  const WebViewJsExecutor._();

  /// 探测页面自身地址的函数体：返回 `location.href`。
  ///
  /// 公开为常量供测试的假控制器识别「这是地址探测而非提取脚本」。
  static const String pageUrlProbeJs = 'return window.location.href;';

  /// 地址探测的单次超时：页面正在跳转时 JS 求值可能长时间不返回。
  static const Duration _probeTimeout = Duration(seconds: 5);

  /// 解析 [controller] 当前文档的真实页面地址。
  ///
  /// 提取脚本的 `{{URL}}`、书架查重、章节落库都必须用这个地址，而不是
  /// `webviewCurrentUrlProvider` 之类的事件跟踪状态：SPA 站点用前端路由
  /// （`history.pushState` / hash）从小说 A 跳到小说 B 时不触发
  /// `onLoadStart/onLoadStop`，跟踪状态停在 A，而页面已经是 B——按 A 落库
  /// 就是「B 的目录混进 A」。
  ///
  /// 候选顺序见 [firstRealPageUrl]：页面自身 `location.href`（与脚本将要
  /// 运行的 DOM 严格一致）→ 原生 `getUrl()` → 调用方兜底 [fallback]
  /// （通常是跟踪状态）。单个来源失败/返回 about:blank 只是继续问下一个，
  /// 全部给不出真实地址才返回 null。
  static Future<String?> resolvePageUrl(
    InAppWebViewController controller, {
    String fallback = '',
  }) async {
    final candidates = <Object?>[];

    try {
      final probed = await controller
          .callAsyncJavaScript(functionBody: pageUrlProbeJs)
          .timeout(_probeTimeout);
      candidates.add(probed?.value);
    } catch (_) {
      // 页面不可求值（正在跳转 / 已销毁）：交给下一来源
    }

    try {
      candidates
          .add((await controller.getUrl().timeout(_probeTimeout))?.toString());
    } catch (_) {
      // 原生通道不可用：交给兜底
    }

    candidates.add(fallback);
    return firstRealPageUrl(candidates);
  }

  /// 安全地把 `{{URL}}` 占位符替换为 URL 字符串。
  ///
  /// 旧实现 `script.replaceAll('{{URL}}', url)` 存在两个风险：
  /// 1. URL 含 `'` / 反斜杠 / `}` 会破坏 JS 字符串字面量，导致脚本语法错误或
  ///    被 `extractAsyncFunctionBody` 误截断（按括号深度找 `}` 收尾）；
  /// 2. URL 含 `'); console.log(1); //` 之类可在 IIFE 内插入可执行语句。
  ///
  /// 这里用 [jsonEncode] 编码 URL，输出是合法 JS 字符串字面量（JSON 字符串
  /// 与 JS 字符串字面量完全等价），再用 [replaceAll] 替换 — 拼接出来的脚本
  /// 仍是合法 JS，URL 内容只会被当作字面量解释，不会逃逸。
  static String replaceUrlPlaceholder(String script, String url) {
    final literal = jsonEncode(url);
    // 占位符按“完整字符串字面量”替换：先吃掉脚本原有的单/双引号或反引号，
    // 再插入 JSON 编码的完整字面量，避免 `'"https://..."'` / `""https://...""`。
    return script
        .replaceAllMapped(
          RegExp(r'''(['"`]){{URL}}\1'''),
          (_) => literal,
        )
        .replaceAll('{{URL}}', literal);
  }

  /// 校验脚本是否符合 `{{URL}}` 占位符规范
  ///
  /// 返回 `null` 表示通过；返回字符串表示具体的校验错误。
  static String? validateScript(String script) {
    // 1. 必须包含 {{URL}} 占位符，且必须真正声明 `PAGE_URL = '{{URL}}'`
    //    （此前只检查字符串包含，脚本随便塞个注释里的 {{URL}} 就能过校验，
    //    运行期守卫见 PAGE_URL 缺失又 fail-open，等于沙箱失效）。
    if (!script.contains('{{URL}}')) {
      return '脚本缺少 {{URL}} 占位符。'
          "请在脚本开头声明: const PAGE_URL = '{{URL}}'; "
          '并在脚本中使用 PAGE_URL 代替硬编码 URL';
    }
    final bool hasPageUrlDecl = RegExp(
      r'''PAGE_URL\s*=\s*(?:'[^']*'|"[^"]*"|`[^`]*`)''',
    ).allMatches(script).any((m) {
      final s = m.group(0) ?? '';
      return s.contains('{{URL}}');
    });
    if (!hasPageUrlDecl) {
      return "脚本必须声明 const PAGE_URL = '{{URL}}'; "
          '以启用同源沙箱守卫（PAGE_URL 缺失时运行期会拒绝所有网络请求）';
    }

    // 2. 禁止硬编码过多完整 URL
    final hardcodedUrlPattern = RegExp(r'https?://[^\s<>]+');
    final hardcodedUrls = hardcodedUrlPattern
        .allMatches(script)
        .where((m) => !m.group(0)!.contains('{{'))
        .map((m) => m.group(0)!)
        .toList();
    if (hardcodedUrls.length > 2) {
      return '脚本中包含 ${hardcodedUrls.length} 个硬编码 URL（最多允许 2 个），'
          '请使用 PAGE_URL 变量代替。'
          '检测到的 URL: ${hardcodedUrls.take(3).join(", ")}';
    }

    // 3. 禁止使用 window.location.href / document.URL / location.href
    if (script.contains('window.location.href') ||
        script.contains('document.URL') ||
        script.contains('location.href')) {
      return '脚本中禁止使用 window.location.href/document.URL/location.href，'
          '请统一使用 PAGE_URL 变量（从 {{URL}} 占位符获取）';
    }

    // 4. 禁止数据外发通道（2026-09 审查 P1：脚本运行在目标站 origin，
    //    能拿到用户在该站的登录态；凭 Cookie/存储/beacon 外发即窃取会话）。
    //    提取任务只需读 DOM，任何跨域外发/凭据访问都没有正当用途。
    // 压缩空白后匹配，避免 `document[ 'cookie' ]` 之类空格变体绕过。
    final String compact = script.replaceAll(RegExp(r'\s+'), '');
    for (final entry in _exfiltrationPatterns.entries) {
      for (final token in entry.value) {
        final compactToken = token.replaceAll(RegExp(r'\s+'), '');
        if (script.contains(token) || compact.contains(compactToken)) {
          return '脚本中禁止使用 ${entry.key}（检测到 "$token"）。'
              '提取脚本只允许读取页面 DOM 并 return 结果，'
              '不允许访问 Cookie/存储或向任何地址发送数据。';
        }
      }
    }

    return null;
  }

  /// 数据外发通道静态拒绝清单：类别 → token 列表。
  /// 子串匹配与规则 3 同强度；运行期另有同源守卫兜底（见
  /// [buildSandboxPreamble]），两层独立生效。
  static const Map<String, List<String>> _exfiltrationPatterns = {
    'Cookie 访问': [
      'document.cookie',
      "document['cookie']",
      'document["cookie"]',
      'document[ "cookie" ]',
    ],
    '本地存储': [
      'localStorage',
      'sessionStorage',
      'indexedDB',
      'caches.open',
    ],
    '数据外发': [
      'sendBeacon',
      'new WebSocket',
      'WebSocket(',
      'new EventSource',
      'EventSource(',
      'import(',
    ],
    '页面跳转': ['window.open', 'location.href =', 'location.href='],
  };

  /// 运行时同源守卫前导代码（叠加在脚本函数体最前面执行）。
  ///
  /// 静态清单可被字符串拼接等手段绕过，这里在执行环境内再拦一层。
  /// 覆盖范围（任一通道都被拦截 → 抛出 `WHIMREAD_SANDBOX:` 错误）：
  /// - fetch / XMLHttpRequest：仅允许与 PAGE_URL 同源的请求
  /// - navigator.sendBeacon：直接禁用
  /// - location.href 写入 / assign / replace：拦截跨域跳转
  /// - HTMLFormElement.submit：拦截表单跨域 POST
  /// - HTMLImageElement.src setter：拦截通过图片 GET 外发数据
  ///
  /// **默认拒绝策略**：守卫自身抛错（非 sandbox 错误）也按 deny 处理，
  /// 避免静默放行绕过（曾出现过 URL 解析异常被吞掉导致跨域请求通过）。
  /// PAGE_URL 由脚本自身声明（校验规则 1 强制），守卫在**调用时**才读取，
  /// 因此前导代码可以放在声明之前。
  static String buildSandboxPreamble() {
    return r'''
/* ==== Whimread 沙箱守卫（自动注入，请勿修改/删除） ==== */
(() => {
  // PAGE_URL 缺失/非法时 fail-closed：不再放行（此前 return true 是沙箱大洞）
  const __wrSameOrigin = (u) => {
    if (typeof PAGE_URL === 'undefined' || !PAGE_URL) return false;
    let origin, target;
    try { origin = new URL(PAGE_URL).origin; } catch (_) { return false; }
    try { target = new URL(String(u), PAGE_URL).origin; } catch (_) { return false; }
    return target === origin;
  };
  const __wrDeny = (why) => {
    throw new Error('WHIMREAD_SANDBOX: ' + why);
  };
  const __wrGuard = (u, why) => {
    if (!__wrSameOrigin(u)) __wrDeny(why + ': ' + u);
  };
  try {
    // 1) fetch / XHR
    if (typeof window !== 'undefined' && typeof window.fetch === 'function') {
      const __wrFetch = window.fetch.bind(window);
      window.fetch = (input, init) => {
        const u = typeof input === 'string' ? input
          : (input && typeof input === 'object' && input.url) ? input.url : '';
        __wrGuard(u, 'fetch 跨域请求被禁止');
        return __wrFetch(input, init);
      };
    }
    if (typeof XMLHttpRequest !== 'undefined') {
      const __wrOpen = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function (m, u) {
        __wrGuard(u, 'XHR 跨域请求被禁止');
        return __wrOpen.apply(this, arguments);
      };
    }
    // 1.5) WebSocket / EventSource / window.open：一律禁用（脚本无正当用途）
    try { if (typeof WebSocket !== 'undefined') window.WebSocket = function () { __wrDeny('WebSocket 被禁止'); }; } catch (_) {}
    try { if (typeof EventSource !== 'undefined') window.EventSource = function () { __wrDeny('EventSource 被禁止'); }; } catch (_) {}
    try { if (typeof window !== 'undefined') window.open = function () { __wrDeny('window.open 被禁止'); }; } catch (_) {}
    // 2) sendBeacon：直接禁用，不区分同异源
    if (typeof navigator !== 'undefined' && navigator.sendBeacon) {
      try {
        Object.defineProperty(navigator, 'sendBeacon', {
          configurable: false,
          value: () => { __wrDeny('sendBeacon 被禁止'); },
        });
      } catch (_) {
        navigator.sendBeacon = () => { __wrDeny('sendBeacon 被禁止'); };
      }
    }
    // 3) location 导航：拦截跨域跳转与赋值
    if (typeof window !== 'undefined' && window.location) {
      try {
        const locProto = Object.getPrototypeOf(window.location);
        if (locProto && !Object.getOwnPropertyDescriptor(locProto, '__wrPatched')) {
          const wrap = (fn) => function (url) {
            if (typeof url === 'string') __wrGuard(url, 'location 跨域跳转被禁止');
            return fn.apply(this, arguments);
          };
          try { locProto.assign = wrap(locProto.assign); } catch (_) {}
          try { locProto.replace = wrap(locProto.replace); } catch (_) {}
          Object.defineProperty(locProto, '__wrPatched', { value: true });
        }
      } catch (_) {}
    }
    // 4) HTMLFormElement.submit：拦截表单 POST 外发
    if (typeof HTMLFormElement !== 'undefined' && HTMLFormElement.prototype) {
      const __wrFormSubmit = HTMLFormElement.prototype.submit;
      HTMLFormElement.prototype.submit = function () {
        try { __wrGuard(this.action || window.location.href, 'form.submit 跨域被禁止'); }
        catch (e) { throw e; }
        return __wrFormSubmit.apply(this, arguments);
      };
    }
    // 4.5) document.cookie / localStorage / sessionStorage：运行时拒绝读取，
    //      防字符串拼接等静态黑名单绕过（如 document['coo'+'kie']）。
    try {
      if (typeof Document !== 'undefined' && Document.prototype) {
        const cookieDesc = Object.getOwnPropertyDescriptor(Document.prototype, 'cookie');
        if (cookieDesc && cookieDesc.get) {
          Object.defineProperty(Document.prototype, 'cookie', {
            configurable: false,
            get() { __wrDeny('document.cookie 被禁止'); },
            set() { __wrDeny('document.cookie 被禁止'); },
          });
        }
      }
    } catch (_) {}
    if (typeof window !== 'undefined') {
      for (const key of ['localStorage', 'sessionStorage']) {
        try {
          Object.defineProperty(window, key, {
            configurable: false,
            get() { __wrDeny(key + ' 被禁止'); },
          });
        } catch (_) {}
      }
    }
    // 5) HTMLImageElement.src setter：拦截图片 GET 外发
    if (typeof HTMLImageElement !== 'undefined') {
      const proto = HTMLImageElement.prototype;
      const desc = Object.getOwnPropertyDescriptor(proto, 'src');
      if (desc && desc.set && !desc.set.__wrPatched) {
        const origSet = desc.set;
        const guardedSet = function (v) {
          if (typeof v === 'string') {
            try { __wrGuard(v, 'Image.src 跨域被禁止'); }
            catch (e) { throw e; }
          }
          return origSet.call(this, v);
        };
        guardedSet.__wrPatched = true;
        Object.defineProperty(proto, 'src', {
          get: desc.get, set: guardedSet,
          configurable: desc.configurable, enumerable: desc.enumerable,
        });
      }
    }
  } catch (e) {
    // 守卫自身初始化失败：拒绝执行以避免安全降级
    throw new Error('WHIMREAD_SANDBOX: 守卫初始化失败 ' + (e && e.message || e));
  }
})();
/* ==== 沙箱守卫结束 ==== */
''';
  }

  /// 将 Agent 生成的 IIFE 脚本转换为 callAsyncJavaScript 函数体
  ///
  /// callAsyncJavaScript(functionBody: body) 会包裹为:
  ///   async function(...){ `body` }
  ///
  /// Agent 生成的脚本有两种格式：
  ///   1. async IIFE: `(async function() { ... })()` → 提取内部函数体
  ///   2. 同步 IIFE: `(function() { ... })()` → 提取内部函数体
  ///   3. 非包裹的函数体 → 原样保留（兼容）
  ///
  /// 返回的函数体首部注入同源守卫前导（[buildSandboxPreamble]）。
  /// 所有路径（含回退）都必须注入：守卫是运行时唯一的网络出口拦截，
  /// 漏注入等于沙箱旁路。
  static String extractAsyncFunctionBody(String script) {
    final trimmed = script.trim();

    // 匹配 (async function() { ... })() 或 (async function(){...})()
    // 也匹配 (function() { ... })() 同步 IIFE
    final iifePattern = RegExp(
      r'^\(\s*(?:async\s+)?function\s*\([^)]*\)\s*\{',
    );
    final match = iifePattern.firstMatch(trimmed);
    if (match == null) return buildSandboxPreamble() + trimmed;

    // 找到第一个 { 的位置
    final firstBrace = trimmed.indexOf('{', match.start);
    if (firstBrace == -1) return buildSandboxPreamble() + trimmed;

    // 找到匹配的最后一个 }（去掉末尾的 )()）。括号计数必须跳过字符串
    // 字面量与注释：字符串/注释里的 { } 不是语法括号，一并计数会把函数体
    // 在字符串中途截断（如 '<div}end>'），拼上前导后必然 JS_SYNTAX_ERROR，
    // agent 还会按诊断去"修"一个本来正确的脚本，陷入重试循环。
    var depth = 0;
    var lastBrace = -1;
    var i = firstBrace;
    while (i < trimmed.length) {
      final ch = trimmed[i];
      if (ch == '{') {
        depth++;
        i++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) {
          lastBrace = i;
          break;
        }
        i++;
      } else if (ch == '\'' || ch == '"' || ch == '`') {
        i = _skipJsStringLiteral(trimmed, i);
      } else if (ch == '/' && i + 1 < trimmed.length && trimmed[i + 1] == '/') {
        // 行注释：跳到行尾
        final nl = trimmed.indexOf('\n', i);
        i = nl == -1 ? trimmed.length : nl + 1;
      } else if (ch == '/' && i + 1 < trimmed.length && trimmed[i + 1] == '*') {
        // 块注释：跳到 */ 之后
        final end = trimmed.indexOf('*/', i + 2);
        i = end == -1 ? trimmed.length : end + 2;
      } else {
        i++;
      }
    }

    if (lastBrace == -1) return buildSandboxPreamble() + trimmed;

    // 提取 { } 之间的内容（去掉外层花括号），首部注入同源守卫前导
    final body = trimmed.substring(firstBrace + 1, lastBrace).trim();
    return buildSandboxPreamble() + body;
  }

  /// 跳过一个 JS 字符串字面量（[start] 指向引号字符），返回结束引号之后的
  /// 下标。处理 `\` 转义；未闭合（截断脚本）时返回末尾，外层按"未找到匹配
  /// 括号"回退为整段保留。模板字面量的 `${...}` 表达式整体随字面量跳过——
  /// 其内部括号自平衡，不参与外层计数是安全的。
  static int _skipJsStringLiteral(String s, int start) {
    final quote = s[start];
    var i = start + 1;
    while (i < s.length) {
      final ch = s[i];
      if (ch == '\\') {
        i += 2; // 跳过转义对（如 \' \" \\）
        continue;
      }
      if (ch == quote) return i + 1;
      i++;
    }
    return s.length;
  }

  /// 将 callAsyncJavaScript 返回值统一转为 JSON 字符串
  ///
  /// - JS 返回 JSON.stringify(...) → value 是 String
  /// - JS 返回普通对象 → value 可能是 Map/List
  /// - JS 返回 null → value 是 null
  static String stringifyJsResult(dynamic result) {
    if (result == null) return jsonEncode({'result': null});
    if (result is String) return result;
    return jsonEncode(result);
  }

  /// 一次式提取脚本执行管线：`{{URL}}` 占位符替换 → IIFE 函数体拆解 →
  /// [InAppWebViewController.callAsyncJavaScript] 执行（默认 120s 超时，
  /// 与 agent execute_js/save_script 对齐）→ 返回值 JSON 字符串化。
  ///
  /// 此前三份手写副本（FAB 添加小说 / FAB 导入书架 / 脚本面板试运行）
  /// 各自维护超时与错误分支，改一处漏两处；收敛到本 API。
  /// [validateScript] 不含在内——三处对校验失败的处置各不相同（降级
  /// 修复 / 返回 null / SnackBar），留在调用方。
  ///
  /// 返回 `resultStr`：脚本返回值的 JSON 字符串。**返回值为 null 不视为
  /// 失败**（走 stringify 兜底），但以 [RunExtractScriptResult.nullResult]
  /// 标记供调用方区分（FAB 添加小说据此走 emptyResult 降级）。
  /// `error`：JS Promise reject / 超时 / 其它异常的诊断，成功为 null。
  static Future<RunExtractScriptResult> runExtractScript(
    InAppWebViewController controller,
    String scriptTemplate,
    String pageUrl, {
    Duration timeout = const Duration(seconds: 120),
  }) async {
    final resolved = replaceUrlPlaceholder(scriptTemplate, pageUrl);
    final functionBody = extractAsyncFunctionBody(resolved);
    try {
      final result = await controller
          .callAsyncJavaScript(functionBody: functionBody)
          .timeout(timeout);
      if (result == null) {
        return RunExtractScriptResult(
          resultStr: stringifyJsResult(null),
          error: null,
          nullResult: true,
        );
      }
      if (result.error != null) {
        return RunExtractScriptResult(
            resultStr: null, error: result.error.toString());
      }
      return RunExtractScriptResult(
          resultStr: stringifyJsResult(result.value), error: null);
    } on TimeoutException {
      return RunExtractScriptResult(
          resultStr: null, error: '脚本执行超时（>${timeout.inSeconds}秒）');
    } catch (e) {
      return RunExtractScriptResult(resultStr: null, error: e.toString());
    }
  }
}

/// [WebViewJsExecutor.runExtractScript] 的结果
class RunExtractScriptResult {
  final String? resultStr;
  final String? error;

  /// callAsyncJavaScript 本身返回 null（平台层无结果）。
  /// 此时 [resultStr] 是 stringify(null) 兜底值、[error] 为 null。
  final bool nullResult;

  const RunExtractScriptResult({
    required this.resultStr,
    required this.error,
    this.nullResult = false,
  });
}
