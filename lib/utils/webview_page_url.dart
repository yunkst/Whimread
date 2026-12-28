/// WebView 页面地址判定工具
///
/// 「当前页面是哪一篇」是三条链路共同的数据归属键：小说 URL → 书架行、
/// novel_chapters、阅读进度。地址取错一次，就把 A 的目录写进 B 名下。
///
/// 地址有多个来源，可靠性依次递减：
///   1. 页面自身 `location.href`——与提取脚本将要运行的 DOM 严格一致
///   2. 原生 `getUrl()`
///   3. 事件跟踪状态（`onLoadStart/onLoadStop` 维护的地址栏状态）——
///      前端路由（`history.pushState` / hash 路由）跳转不触发这两个事件，
///      SPA 站点上会停在上一页
///
/// Android 的 `loadDataWithBaseURL` / `initialData` 页面与 WebView 刚创建时的
/// 隐式空白文档，前两个来源都会报 `about:blank`——它说明不了「页面是哪一篇」，
/// 调用方必须继续问下一个来源。本工具集中这两个纯判定，供
/// [WebViewJsExecutor.resolvePageUrl]、地址栏状态与 headless 加载器共用。
library;

/// `about:blank` 与空白串都不是真实页面地址。
bool isRealPageUrl(String? url) {
  if (url == null) return false;
  final trimmed = url.trim();
  return trimmed.isNotEmpty && trimmed != 'about:blank';
}

/// 按候选顺序（可靠 → 兜底）返回第一个真实页面地址；全部无效返回 null。
String? firstRealPageUrl(Iterable<Object?> candidates) {
  for (final candidate in candidates) {
    if (candidate is String && isRealPageUrl(candidate)) {
      return candidate.trim();
    }
  }
  return null;
}
