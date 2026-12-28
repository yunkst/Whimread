/// 分页阅读跨层共享类型（不依赖 widgets，供 controllers / widgets 共用）。
library;

import '../services/reader_pagination/reader_paginator.dart';

/// 水平三等分点击热区（分页点击翻页规范）。
abstract final class ReaderPageTapZones {
  /// 左 1/3 与中间区的分界（恰在边界上的点归中间区，中间永不翻页）。
  static const double previousBoundary = 1 / 3;

  /// 中间区与右 1/3 的分界（恰在边界上的点归中间区）。
  static const double nextBoundary = 2 / 3;

  static ReaderTapZone zoneAt(double fraction) {
    if (fraction < previousBoundary) return ReaderTapZone.previous;
    if (fraction > nextBoundary) return ReaderTapZone.next;
    return ReaderTapZone.menu;
  }
}

/// 页面点击所属热区。
enum ReaderTapZone { previous, menu, next }

/// 跨章翻页目标页快照。
///
/// [pages]/[displayParagraphs] 非空时复用控制器预分页结果；为空时由
/// ReaderPageView 按当前排版参数现场切页（独立测试/降级路径）。
class ReaderBoundaryTarget {
  final String chapterKey;
  final int chapterIndex;
  final List<String> rawParagraphs;

  /// 目标页索引；null = 下一章首页(0) / 上一章末页。
  final int? pageIndex;

  /// 章节完整正文（跨章落定后父层同步全局内容状态用）。
  final String? content;

  final List<String>? displayParagraphs;
  final List<ReaderPageLayout>? pages;

  const ReaderBoundaryTarget({
    required this.chapterKey,
    required this.chapterIndex,
    required this.rawParagraphs,
    this.pageIndex,
    this.content,
    this.displayParagraphs,
    this.pages,
  });
}
