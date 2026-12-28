/// 分页程序化导航契约（ReaderPageView 实现，分页会话控制器消费）。
library;

import 'reading_anchor.dart';

abstract class ReaderPageNavigation {
  /// 当前页（排版前不可用时为 0）。
  int get currentPage;

  /// 页数（排版前不可用时为 0）。
  int get pageCount;

  /// 定位到指定页（无动画，越界收敛到末页）。
  void jumpToPage(int page);

  /// 定位到章内锚点（书签/列表条目跳转；章不匹配或越界时忽略）。
  void jumpToAnchor(ReadingAnchor anchor, String chapterUrl);

  /// 当前页的阅读锚点（写进度用；无内容或章节不匹配时 null）。
  ReadingAnchor? currentAnchor(String chapterUrl);
}
