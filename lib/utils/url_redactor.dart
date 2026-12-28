/// URL 日志脱敏与站点域匹配。
///
/// 日志不保留 userinfo、query 和 fragment；这些部分常含 Cookie、token、
/// 登录跳转参数。工具结果中的业务 URL 不使用此类脱敏。
class UrlRedactor {
  const UrlRedactor._();

  static final RegExp _urlPattern =
      RegExp(r"""https?://[^\s<>"'`]+""", caseSensitive: false);

  static String redact(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        !uri.hasAuthority) {
      return value;
    }
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: uri.path,
    ).toString();
  }

  static String redactText(String value) {
    return value.replaceAllMapped(_urlPattern, (match) {
      final raw = match.group(0)!;
      // 句末标点不属于 URL；避免日志脱敏后吞掉标点。
      final trailing = RegExp(r'[),.;!?]+$').stringMatch(raw) ?? '';
      final body = trailing.isEmpty
          ? raw
          : raw.substring(0, raw.length - trailing.length);
      return '${redact(body)}$trailing';
    });
  }

  static String domainFromUrl(String value) {
    return Uri.tryParse(value)?.host.toLowerCase() ?? '';
  }

  static String domainTag(String url) => 'domain:${domainFromUrl(url)}';

  static bool isSameOrSubdomain(String candidate, String parent) {
    final host = candidate.toLowerCase().replaceAll(RegExp(r'\.+$'), '');
    final base = parent.toLowerCase().replaceAll(RegExp(r'\.+$'), '');
    if (host.isEmpty || base.isEmpty) return false;
    return host == base || host.endsWith('.$base');
  }
}
