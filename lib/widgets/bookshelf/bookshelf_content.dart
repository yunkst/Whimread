import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/continue_reading_providers.dart';
import '../../models/bookshelf.dart';
import '../../models/novel.dart';
import '../../utils/shelf_filter.dart';
import 'bookshelf_status_view.dart';
import 'bookshelf_toolbar.dart';
import 'continue_reading_card.dart';
import 'shelf_grid_card.dart';
import 'shelf_list_row.dart';

/// 搜索态：搜索条 + 过滤结果列表
class BookshelfSearchResults extends StatelessWidget {
  final ShelfViewData viewData;
  final String searchText;
  final Widget searchBar;
  final String Function(Novel) sourceLabel;
  final ValueChanged<Novel> onTapNovel;
  final void Function(Novel novel, int total) onMenu;
  final ValueChanged<Novel> onOpenBookPage;

  const BookshelfSearchResults({
    super.key,
    required this.viewData,
    required this.searchText,
    required this.searchBar,
    required this.sourceLabel,
    required this.onTapNovel,
    required this.onMenu,
    required this.onOpenBookPage,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        searchBar,
        Expanded(
          child: viewData.visible.isEmpty
              ? BookshelfEmptyView(
                  title: '没有找到「$searchText」',
                  subtitle: '换个关键词，或去找书看看。',
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                  itemCount: viewData.visible.length,
                  itemBuilder: (context, index) {
                    final novel = viewData.visible[index];
                    final total = viewData.totals[novel.url] ?? 0;
                    return RepaintBoundary(
                      child: ShelfListRow(
                        novel: novel,
                        totalChapters: total,
                        sourceLabel: sourceLabel(novel),
                        onTap: () => onTapNovel(novel),
                        onMenu: () => onMenu(novel, total),
                        onOpenBookPage: () => onOpenBookPage(novel),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// 常规态：页头 + 续读卡 + 筛选 chips + 双视图
class BookshelfShelfBody extends StatelessWidget {
  final ShelfViewData viewData;
  final List<Bookshelf> shelves;
  final bool gridView;
  final ShelfFilter filter;
  final ShelfSort sort;
  final String searchText;
  final Widget searchBar;
  final Future<void> Function() onRefresh;
  final VoidCallback onOpenCompanion;
  final ValueChanged<bool> onGridViewChanged;
  final VoidCallback onActivateSearch;
  final VoidCallback onRefreshShelf;
  final ValueChanged<ShelfFilter> onFilterChanged;
  final ValueChanged<ShelfSort> onSortChanged;
  final ValueChanged<Novel> onContinue;
  final void Function(Novel novel, int total) onMenu;
  final ValueChanged<Novel> onOpenBookPage;

  const BookshelfShelfBody({
    super.key,
    required this.viewData,
    required this.shelves,
    required this.gridView,
    required this.filter,
    required this.sort,
    required this.searchText,
    required this.searchBar,
    required this.onRefresh,
    required this.onOpenCompanion,
    required this.onGridViewChanged,
    required this.onActivateSearch,
    required this.onRefreshShelf,
    required this.onFilterChanged,
    required this.onSortChanged,
    required this.onContinue,
    required this.onMenu,
    required this.onOpenBookPage,
  });

  @override
  Widget build(BuildContext context) {
    final visible = viewData.visible;
    final totals = viewData.totals;
    final bool showHero =
        filter.kind == ShelfFilterKind.all && searchText.isEmpty;
    final siteShelves = shelves.where((s) => s.isSiteShelf).toList();

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: BookshelfHeader(
              viewData: viewData,
              gridView: gridView,
              onOpenCompanion: onOpenCompanion,
              onGridViewChanged: onGridViewChanged,
              onActivateSearch: onActivateSearch,
              onRefreshShelf: onRefreshShelf,
            ),
          ),
          // 搜索条（常驻入口：点搜索钮激活）
          SliverToBoxAdapter(child: searchBar),
          // 续读卡（仅全部筛选 + 无搜索词）
          if (showHero)
            SliverToBoxAdapter(
              child: BookshelfContinueReadingHero(
                onContinue: onContinue,
                onOpenBookPage: onOpenBookPage,
              ),
            ),
          // 筛选 chips + 排序
          SliverToBoxAdapter(
            child: BookshelfFilterChips(
              viewData: viewData,
              filter: filter,
              sort: sort,
              siteShelves: siteShelves,
              onFilterChanged: onFilterChanged,
              onSortChanged: onSortChanged,
            ),
          ),
          // 书列
          if (visible.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: BookshelfEmptyView(
                title: searchText.isEmpty ? '该筛选下暂无书目' : '没有找到「$searchText」',
                subtitle: '换个筛选，或去站点找找。',
              ),
            )
          else if (gridView)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 60),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 20,
                  crossAxisSpacing: 14,
                  // 固定宽高比会把文字区压扁（360dp 两行书名/大字体必溢出）；
                  // 按列宽 + 系统字体缩放动态算卡片总高。
                  mainAxisExtent: _shelfGridCardExtent(context),
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final novel = visible[index];
                    return ShelfGridCard(
                      key: ValueKey(novel.url),
                      novel: novel,
                      totalChapters: totals[novel.url] ?? 0,
                      onTap: () => onContinue(novel),
                      onMenu: () => onMenu(novel, totals[novel.url] ?? 0),
                    );
                  },
                  childCount: visible.length,
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 60),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final novel = visible[index];
                    return RepaintBoundary(
                      child: ShelfListRow(
                        key: ValueKey(novel.url),
                        novel: novel,
                        totalChapters: totals[novel.url] ?? 0,
                        sourceLabel: bookshelfSourceLabel(novel),
                        onTap: () => onContinue(novel),
                        onMenu: () => onMenu(novel, totals[novel.url] ?? 0),
                        onOpenBookPage: () => onOpenBookPage(novel),
                      ),
                    );
                  },
                  childCount: visible.length,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 续读卡：仅「全部筛选 + 无搜索词」时挂载，条件 watch continueReadingInfoProvider。
class BookshelfContinueReadingHero extends ConsumerWidget {
  final ValueChanged<Novel> onContinue;
  final ValueChanged<Novel> onOpenBookPage;

  const BookshelfContinueReadingHero({
    super.key,
    required this.onContinue,
    required this.onOpenBookPage,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(continueReadingInfoProvider).when(
          loading: () => const SizedBox(height: 120),
          error: (_, __) => const SizedBox.shrink(),
          data: (info) => info == null
              ? const SizedBox(height: 8)
              : ContinueReadingCard(
                  data: ContinueReadingCardData(
                    novel: info.novel,
                    chapterIndex: info.chapterIndex,
                    chapterName: stripChapterPrefix(info.chapter.title),
                    lastLine: info.lastLine,
                    percent: info.percent,
                    totalChapters: info.totalChapters,
                  ),
                  onRead: () => onContinue(info.novel),
                  onOpenBookPage: () => onOpenBookPage(info.novel),
                ),
        );
  }
}

/// 三列网格卡总高：封面 3:4 + 两行书名 + 作者 + 间距 + 进度条，
/// 随列宽与 textScaler 自适应（防窄屏/大字体溢出）。
double _shelfGridCardExtent(BuildContext context) {
  final double screenW = MediaQuery.sizeOf(context).width;
  const double horizontalPadding = 40.0;
  const double crossSpacing = 14.0;
  final double cardW =
      ((screenW - horizontalPadding - crossSpacing * 2) / 3).clamp(60.0, 200.0);
  final double scale = MediaQuery.textScalerOf(context).scale(1.0);
  final double titleH = 13.5 * 1.3 * 2 * scale;
  final double authorH = 11.5 * 1.25 * scale;
  return (cardW * 4 / 3 + 6 + titleH + 2 + authorH + 6 + 2 + 6).ceilToDouble();
}

String bookshelfSourceLabel(Novel novel) =>
    novel.url.startsWith('custom://') ? '原创' : _hostOf(novel.url);

String _hostOf(String url) {
  final uri = Uri.tryParse(url);
  return (uri == null || uri.host.isEmpty) ? '站点' : uri.host;
}

/// 去掉章节标题的「第 N 章　」前缀（续读卡眉行；兼容中文数字章节）
String stripChapterPrefix(String title) {
  return title
      .replaceFirst(RegExp(r'^第\s*[0-9一二三四五六七八九十百千零两]+\s*[章回节]\s*'), '')
      .trim();
}
