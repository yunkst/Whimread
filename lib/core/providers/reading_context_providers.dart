import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 当前阅读上下文
///
/// 记录用户在哪个小说/章节页面，用于 AI 聊天时注入上下文。
class ReadingContext {
  /// 当前小说名称
  final String? novelTitle;

  /// 当前章节名称
  final String? chapterTitle;

  /// 小说 URL（唯一标识，可用于查询详细信息）
  final String? novelUrl;

  /// 当前章节 URL（唯一标识，仅阅读器内设置；目录页/书架页无「正在阅读的章」
  /// 语义，保持 null——create_side_story 依赖它判断真正的阅读态）
  final String? chapterUrl;

  /// 划词引用（UI 2.0 P2）：选句菜单「问 AI」带入的选中文字。
  /// 伴读对话头显示引用条；未划词时为 null。
  final String? quote;

  const ReadingContext({
    this.novelTitle,
    this.chapterTitle,
    this.novelUrl,
    this.chapterUrl,
    this.quote,
  });

  /// 是否有有效的阅读上下文
  bool get hasContext => novelTitle != null;

  /// 清除上下文的快捷方法
  static const none = ReadingContext();
}

/// 全局阅读上下文 Provider
///
/// 用于在 Agent 聊天时注入当前小说/章节信息。
final readingContextProvider = StateProvider<ReadingContext>((ref) {
  return const ReadingContext();
});
