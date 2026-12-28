/// WebView 提取场景的可变页面上下文。
///
/// [url] 是最近一次已确认的实际页面 URL；[generation] 只在导航提交时递增，
/// 用于拒绝旧导航/旧试运行完成后的迟到 URL 覆盖。
class WebViewExtractPageContext {
  WebViewExtractPageContext(this._url);

  String _url;
  int _generation = 0;

  String get url => _url;
  int get generation => _generation;

  /// 提交一次导航（含重定向）最终实际 URL，返回当前生效 URL。
  String commitNavigation(String requestedUrl, String actualUrl,
      {int? expectedGeneration}) {
    if (expectedGeneration != null && expectedGeneration != _generation) {
      return _url;
    }
    final next = actualUrl.isNotEmpty && actualUrl != 'about:blank'
        ? actualUrl
        : requestedUrl;
    if (next.isNotEmpty) {
      _url = next;
    }
    _generation++;
    return _url;
  }

  /// 仅观察 WebView 当前 URL，不创建新的导航代次。
  String observeUrl(String actualUrl) {
    // Android initialData 的 getUrl() 常返回 about:blank，但 baseUrl 已由
    // 场景上下文提供；不能用空文档地址覆盖有效页面 URL。
    if (actualUrl.isNotEmpty && actualUrl != 'about:blank') {
      _url = actualUrl;
    }
    return _url;
  }
}
