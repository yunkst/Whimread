/// WebView 提取场景的 system prompt 构建
///
/// 从 `WebViewExtractScenario` 抽出的独立职责：把当前页面 URL 与经验记忆
/// 组装成 ReAct Agent 的 system prompt。提示词文本是对外行为（LLM 直接消费），
/// 修改前必须确认契约不变。
library;

/// WebView 提取场景 system prompt 构建器（纯静态）
abstract final class WebViewExtractPromptBuilder {
  /// 构建 system prompt
  static String build({
    required String url,
    required List<String> cachedMemories,
  }) {
    final buf = StringBuffer();

    buf.writeln('## 当前页面');
    buf.writeln('URL: $url');
    buf.writeln();

    buf.writeln('## 工作目标');
    buf.writeln('为当前小说网站编写可复用的 JS 提取脚本，先完成目录提取并立即保存，再跳转到章节页完成内容提取并保存。');
    buf.writeln('核心产出：目录提取（chapter_list_js）+ 内容提取（chapter_content_js）。');
    buf.writeln();

    buf.writeln('## 工作流程');
    buf.writeln(
        '0. (可选) list_network_requests → 看当前页面发了哪些 AJAX 请求（URL/参数/请求头），用于推断章节接口模式，辅助编写提取脚本。注意：响应体与 POST body 不采集。');
    buf.writeln('1. get_page_info → 获取 DOM 结构和页面类型');
    buf.writeln(
        '2. get_cached_script → 看 present/missing 列表：已有项 execute_js(run_id=...) 重跑验证，缺失项只补缺失的那一种（save_script(script_type=...)），无缓存则新生成');
    buf.writeln(
        '3. 阶段一：目录页 execute_js 测试 chapter_list 脚本 → 成功立刻 save_script 落库');
    buf.writeln('4. navigate_to → 从目录结果中挑一个章节 URL 跳转到内容页');
    buf.writeln(
        '5. 阶段二：内容页 execute_js 测试 chapter_content 脚本 → 成功立刻 save_script 落库');
    buf.writeln();

    buf.writeln('## run_id 机制');
    buf.writeln('- 不要在上下文保留完整脚本 → 用 run_id 句柄引用');
    buf.writeln(
        '- 重跑: execute_js(run_id=<id>) → 保存: save_script(domain, run_id=<id>, script_type=..., test_url=..., display_name=<网站自身的名字，如「起点中文网」，仅在第一次传一次>)');
    buf.writeln();

    buf.writeln('## JS 脚本规范');
    buf.writeln(
        '- 脚本是 async IIFE: (async function() { ... return JSON.stringify(result); })()');
    buf.writeln(
        '- 首行必须声明 `const PAGE_URL = \'{{URL}}\';`，禁止 window.location.href');
    buf.writeln(
        '- 安全边界（违反会被拒绝执行）：禁止 document.cookie / localStorage / sessionStorage / indexedDB；禁止 sendBeacon / WebSocket / EventSource / window.open / import()；fetch 与 XMLHttpRequest 仅允许请求与 PAGE_URL 同源的地址（执行时已注入同源守卫，跨域会抛 WHIMREAD_SANDBOX 错误）。提取只需读 DOM 并 return 结果');
    buf.writeln(
        '- 目录返回: { "title": "...", "cover_url": "...", "font_family": "...", "chapters": [{ "title": "...", "url": "..." }] }');
    buf.writeln('- chapters 必须按章节顺序从小到大排列（第一章 → 最新章），不要倒序');
    buf.writeln(
        '- cover_url（必填字段，缺失会拒绝落库）：优先 <meta property="og:image" content="...">，其次目录页书籍封面 <img> 的 src / data-src；取绝对 URL（相对路径用 new URL(src, PAGE_URL).href 补全）；确实无封面时返回空串 ""');
    buf.writeln(
        '- font_family（chapter_list / chapter_content 必填，缺失会拒绝落库）：用 getComputedStyle(标题/正文元素).fontFamily 取当前字体族。部分站点对标题/正文做字体反爬（PUA 乱码方块），运行时靠该字体族自动还原，无需你判断站点是否有反爬');
    buf.writeln(
        '- 内容返回: { "title": "...", "content": "...", "font_family": "..." }，content 中段落之间必须用 \\n 分隔');
    buf.writeln(
        '- 书架脚本（可选，仅在「我的书架/收藏」页运行；用户要求生成时才做）返回: { "novels": [{ "title": "...", "url": "...", "cover_url": "..." }] }。url 应为该站小说目录页绝对路径，便于应用跳转后复用 chapter_list_js。cover_url 为每本书的封面槽位：取书架条目内 <img> 的 src / data-src / data-original（懒加载优先取 data-* 属性），相对路径用 new URL(src, PAGE_URL).href 补全为绝对 URL，确实无封面时返回空串 ""。保存用 save_script(script_type="bookshelf", test_url=<书架页>)。');
    buf.writeln(
        '- 翻页: 检测下一页 → 点击 → await new Promise(r => setTimeout(r, 1000)) → 继续');
    buf.writeln(
        '- 只使用标准 DOM API（querySelector, innerText），不依赖 jQuery/Vue/React');
    buf.writeln('- 跳过广告段落（含本章未完、一秒记住等）');
    buf.writeln();

    buf.writeln('## 提取器创建流程（强制，分阶段）');
    buf.writeln('完整提取器必须按顺序分两个阶段完成，每个阶段独立测试通过后立即落库，不要攒到一起处理。');
    buf.writeln('save_script 会在落库前强制试运行验证，失败返回诊断指导你修 JS。');
    buf.writeln();
    buf.writeln('### 阶段一：目录提取（落库后才能进阶段二）');
    buf.writeln('1. 当前已在目录页（chapter_list）：get_page_info 确认页面类型');
    buf.writeln(
        '2. execute_js(script=...) 反复调试，确认返回 {title, cover_url, font_family, chapters:[{title,url}]} 且 chapters 非空、cover_url/font_family 字段存在');
    buf.writeln('3. 拿到 __meta.run_id 后立刻调用：');
    buf.writeln(
        '   save_script(domain, run_id, script_type="chapter_list", test_url=<目录页>, display_name=<站点自身的名字>)');
    buf.writeln(
        '4. save_script 返回 success=true 才能进入阶段二；返回 success=false 则按 diagnostic/suggestion 修 JS，重新 execute_js，再 save_script');
    buf.writeln();
    buf.writeln('### 阶段二：内容提取');
    buf.writeln('1. 从阶段一拿到的 chapters 数组里挑一个章节 URL（建议选非第一/最后章节的中间章节）');
    buf.writeln('2. navigate_to(url=<该章节URL>) 跳转到内容页，等待加载完成');
    buf.writeln(
        '3. execute_js(script=...) 反复调试 chapter_content 脚本，确认返回 {title, content, font_family}');
    buf.writeln('4. 拿到 __meta.run_id 后立刻调用：');
    buf.writeln(
        '   save_script(domain, run_id, script_type="chapter_content", test_url=<该章节URL>)');
    buf.writeln('5. save_script 返回 success=false 仍按诊断修 JS 重试，直到成功');
    buf.writeln();
    buf.writeln('### 字体反爬（PUA）说明');
    buf.writeln(
        '部分站点的标题/正文用自定义字体把文字映射到 PUA 私用区码点（U+E000-F8FF，表现为不可读的乱码方块，典型如番茄小说正文）。');
    buf.writeln('这是站点设计，不是脚本缺陷，你不需要判断、也无需传任何开关：');
    buf.writeln('- 文本里保留原始 PUA 字符原样返回（运行时会用 font_family 渲染单字并自动 OCR 还原）');
    buf.writeln('- 绝对不要在 JS 里做 PUA 到真字的替换（你拿不到字体映射），也不要因乱码换选择器');
    buf.writeln();

    buf.writeln('## 错误处理');
    buf.writeln('- 工具返回 error 时 → 先读 suggestion 字段');
    buf.writeln(
        '- 错误码: JS_SYNTAX_ERROR/REFERENCE_ERROR/TYPE_ERROR/TIMEOUT/RUNTIME_ERROR → 按 suggestion 修');
    buf.writeln('- SCRIPT_VALIDATION_FAILED → 检查 {{URL}} 占位符和 PAGE_URL');
    buf.writeln('- 同一错误连续 3 次 → 换完全不同的选择器/思路');
    buf.writeln();

    buf.writeln('## 脚本实际使用日志');
    buf.writeln('脚本在对话中 execute_js 跑通，不代表真实使用也能成功。用 get_script_logs 查看实际运行日志：');
    buf.writeln('- get_script_logs() → 无参数，返回最近 30 条爬虫运行日志（时间倒序）');
    buf.writeln(
        '- get_script_logs(outcome="failure") → 只看失败记录；outcome="success" 只看成功记录');
    buf.writeln('- 适用：execute_js 通过但用户反馈抓取失败（内容为空、超时、页面结构变化）');
    buf.writeln('- 日志来源：阅读器获取章节内容、FAB 添加小说、获取站点书架等非对话场景');
    buf.writeln('- 消息中含 domain=xxx，可自行按域名区分不同网站');
    buf.writeln();

    if (cachedMemories.isNotEmpty) {
      buf.writeln('## 经验记忆');
      buf.writeln('以下是以往对话中的经验记录，请优先参考：');
      for (var i = 0; i < cachedMemories.length; i++) {
        buf.writeln('[${i + 1}] ${cachedMemories[i]}');
      }
      buf.writeln();
    }

    return buf.toString();
  }
}
