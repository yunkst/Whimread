/// 书架筛选/排序纯逻辑（UI 2.0 P3 · design/ui-redesign-v4 01 书架屏）
///
/// 筛选语义（与原型 70-core.js 一致，「有更新」因无更新数据源未纳入）：
/// - 全部 / 原创（custom:// 前缀）/ 站点（按 URL host 匹配动态站点 chip）
/// - 在读：有阅读记录且未读完；读完：阅读进度 ≥ 100%
///   （进度 = lastReadChapterIndex / 章节总数，总数由缓存统计提供）
/// 排序：最近阅读（lastReadTime 降序，无记录靠后）/ 书名（拼音序由
/// String.compareTo 近似，中文按码位排序与系统排序器一致）
library;

import '../models/novel.dart';

/// 筛选类别（动态站点 chip 以 [host] 区分）
enum ShelfFilterKind { all, original, reading, finished, site }

/// 筛选条件：固定类别或站点 host
class ShelfFilter {
  final ShelfFilterKind kind;
  final String? siteHost;

  const ShelfFilter.all()
      : kind = ShelfFilterKind.all,
        siteHost = null;
  const ShelfFilter.original()
      : kind = ShelfFilterKind.original,
        siteHost = null;
  const ShelfFilter.reading()
      : kind = ShelfFilterKind.reading,
        siteHost = null;
  const ShelfFilter.finished()
      : kind = ShelfFilterKind.finished,
        siteHost = null;
  const ShelfFilter.site(this.siteHost) : kind = ShelfFilterKind.site;

  static const ShelfFilter defaultFilter = ShelfFilter.all();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ShelfFilter && other.kind == kind && other.siteHost == siteHost;

  @override
  int get hashCode => Object.hash(kind, siteHost);
}

/// 排序方式
enum ShelfSort { recent, title }

/// 小说 URL 的站点 host（custom:// 原创无 host 返回 null）
String? novelSiteHost(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  final host = uri.host;
  return host.isEmpty ? null : host;
}

/// 是否有阅读记录。
///
/// bookshelf.lastReadChapter 列默认 0，无法单靠索引区分「从未打开」与
/// 「只读了第 1 章」：优先用 lastReadTime（null = 从未阅读）判定；兼容
/// 未填充 lastReadTime 的旧数据/测试夹具，回退到章节索引 > 0。
bool hasReadingRecord(Novel novel) =>
    novel.lastReadTime != null ||
    (novel.lastReadChapterIndex != null && novel.lastReadChapterIndex! > 0);

/// 阅读进度（0~1）：读到第 N 章（0 基 index）即该章已开始，
/// 进度 = (index + 1) / 章节总数，读到最后一章 = 100%（可进入「读完」）。
/// 无记录或无总数 = 0。
double readPercent(Novel novel, int totalChapters) {
  if (!hasReadingRecord(novel) || totalChapters <= 0) return 0;
  final int idx = novel.lastReadChapterIndex ?? 0;
  final v = (idx + 1) / totalChapters;
  return v.clamp(0.0, 1.0);
}

/// 单本筛选判定
bool matchesShelfFilter(
  Novel novel,
  ShelfFilter filter,
  int totalChapters,
) {
  switch (filter.kind) {
    case ShelfFilterKind.all:
      return true;
    case ShelfFilterKind.original:
      return novel.url.startsWith('custom://');
    case ShelfFilterKind.site:
      return novelSiteHost(novel.url) == filter.siteHost;
    case ShelfFilterKind.reading:
      final p = readPercent(novel, totalChapters);
      return hasReadingRecord(novel) && p > 0 && p < 1;
    case ShelfFilterKind.finished:
      return readPercent(novel, totalChapters) >= 1;
  }
}

/// 搜索匹配：书名或作者包含关键词（忽略大小写；空词全过）
bool matchesSearch(Novel novel, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  return novel.title.toLowerCase().contains(q) ||
      novel.author.toLowerCase().contains(q);
}

/// 一次书架派生的结果：可见书目、章节总数与各筛选计数。
///
/// 搜索输入、书架数据或排序变化时重新计算一次，UI 与 itemBuilder 只读结果，
/// 避免每个卡片重复统计、过滤、排序或构造 totalsMap。
class ShelfViewData {
  final int totalCount;
  final List<Novel> visible;
  final Map<String, int> totals;
  final Map<ShelfFilter, int> counts;

  const ShelfViewData({
    required this.totalCount,
    required this.visible,
    required this.totals,
    required this.counts,
  });

  int countOf(ShelfFilter filter) => counts[filter] ?? 0;
}

/// 派生书架视图（纯函数，可单测；无 Riverpod / BuildContext 依赖）。
ShelfViewData deriveShelfView({
  required List<Novel> novels,
  required ShelfFilter filter,
  required ShelfSort sort,
  required String query,
  required Map<String, int> lastReadTimes,
  required Map<String, int> totals,
  required List<ShelfFilter> countedFilters,
}) {
  final counts = <ShelfFilter, int>{};
  for (final candidate in countedFilters) {
    counts[candidate] = novels
        .where((n) => matchesShelfFilter(n, candidate, totals[n.url] ?? 0))
        .length;
  }
  return ShelfViewData(
    totalCount: novels.length,
    visible: applyShelfView(
      novels: novels,
      filter: filter,
      sort: sort,
      query: query,
      lastReadTimes: lastReadTimes,
      totals: totals,
    ),
    totals: totals,
    counts: counts,
  );
}

/// 筛选 + 排序一步到位
///
/// [lastReadTimes]：novelUrl → lastReadTime（毫秒），「最近阅读」排序用；
/// [totals]：novelUrl → 章节总数，「在读/读完」判定用（缺失按 0）。
List<Novel> applyShelfView({
  required List<Novel> novels,
  required ShelfFilter filter,
  required ShelfSort sort,
  required String query,
  required Map<String, int> lastReadTimes,
  required Map<String, int> totals,
}) {
  final filtered = novels
      .where((n) =>
          matchesSearch(n, query) &&
          matchesShelfFilter(n, filter, totals[n.url] ?? 0))
      .toList();
  switch (sort) {
    case ShelfSort.recent:
      filtered.sort((a, b) {
        final at = lastReadTimes[a.url] ?? 0;
        final bt = lastReadTimes[b.url] ?? 0;
        if (at != bt) return bt - at; // 新的在前
        return a.title.compareTo(b.title);
      });
    case ShelfSort.title:
      filtered.sort((a, b) => a.title.compareTo(b.title));
  }
  return filtered;
}
