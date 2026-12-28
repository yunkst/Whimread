import 'package:flutter/foundation.dart';

import '../models/bookshelf.dart';
import '../models/novel.dart';
import '../utils/shelf_filter.dart';

/// 书架派生视图缓存。
///
/// 仅数据源、筛选条件、排序或已提交的搜索词变化时重算；同一次 build 的
/// 页头、chips 与列表共享结果，避免卡片重复统计、过滤、排序。
class BookshelfViewCache {
  // 派生缓存：仅数据源、筛选条件或已提交的搜索词变化时重算。
  List<Novel> _derivedNovels = const [];
  List<Bookshelf> _derivedShelves = const [];
  Map<String, int> _derivedTotals = const {};
  Map<String, int> _derivedLastReadTimes = const {};
  String _derivedQuery = '';
  ShelfFilter _derivedFilter = ShelfFilter.defaultFilter;
  ShelfSort _derivedSort = ShelfSort.recent;
  bool _hasDerivedView = false;
  late ShelfViewData _viewData;

  /// 只在派生输入真正变化时计算；同一次 build 的页头、chips 与列表共享结果。
  ShelfViewData sync({
    required List<Novel> novels,
    required List<Bookshelf> shelves,
    required Map<String, int> totals,
    required Map<String, int> lastReadTimes,
    required ShelfFilter filter,
    required ShelfSort sort,
    required String query,
  }) {
    if (_hasDerivedView &&
        identical(novels, _derivedNovels) &&
        identical(shelves, _derivedShelves) &&
        mapEquals(totals, _derivedTotals) &&
        mapEquals(lastReadTimes, _derivedLastReadTimes) &&
        _derivedQuery == query &&
        _derivedFilter == filter &&
        _derivedSort == sort) {
      return _viewData;
    }
    _derivedNovels = novels;
    _derivedShelves = shelves;
    _derivedTotals = totals;
    _derivedLastReadTimes = lastReadTimes;
    _derivedQuery = query;
    _derivedFilter = filter;
    _derivedSort = sort;
    _hasDerivedView = true;
    final siteShelves = shelves.where((s) => s.isSiteShelf);
    return _viewData = deriveShelfView(
      novels: novels,
      filter: filter,
      sort: sort,
      query: query,
      lastReadTimes: lastReadTimes,
      totals: totals,
      countedFilters: [
        const ShelfFilter.original(),
        const ShelfFilter.reading(),
        const ShelfFilter.finished(),
        for (final shelf in siteShelves) ShelfFilter.site(shelf.domain),
      ],
    );
  }
}
