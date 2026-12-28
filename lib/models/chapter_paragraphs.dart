/// 正文章节段落拆分纯逻辑（滚动分段 / 分页窗口 / 会话共用）。
abstract final class ChapterParagraphs {
  /// 按显示层一致规则拆分正文（按 '\n' 拆 + 过滤空行）。
  static List<String> split(String content) =>
      content.split('\n').where((p) => p.trim().isNotEmpty).toList();
}
