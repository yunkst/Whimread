import 'package:flutter/material.dart';

import '../../constants/chapter_constants.dart';
import '../../core/providers/chapter_list_providers.dart';
import '../../core/theme/app_colors.dart';
import '../../models/chapter.dart';
import '../../models/novel.dart';
import '../chapter_list/chapter_list_item.dart';
import '../chapter_list/empty_chapters_view.dart';
import '../chapter_list/reorderable_chapter_item.dart';
import 'book_page_pagination.dart';

/// 作品页「目录」页签。
class BookPageChaptersTab extends StatelessWidget {
  final Novel novel;
  final ChapterListState state;
  final ChapterListLogic notifier;
  final ScrollController scrollController;
  final Map<String, int> sideStoryCounts;
  final Map<String, int> markCounts;
  final VoidCallback onToggleReordering;
  final VoidCallback onSearch;
  final VoidCallback onRefresh;
  final VoidCallback onCreateChapter;
  final ValueChanged<Chapter> onChapterTap;
  final ValueChanged<Chapter> onSideStoryTap;
  final ValueChanged<Chapter> onChapterLongPress;
  final ValueChanged<int> onInsertChapter;
  final void Function(Chapter chapter, int index) onDeleteChapter;

  const BookPageChaptersTab({
    super.key,
    required this.novel,
    required this.state,
    required this.notifier,
    required this.scrollController,
    required this.sideStoryCounts,
    required this.markCounts,
    required this.onToggleReordering,
    required this.onSearch,
    required this.onRefresh,
    required this.onCreateChapter,
    required this.onChapterTap,
    required this.onSideStoryTap,
    required this.onChapterLongPress,
    required this.onInsertChapter,
    required this.onDeleteChapter,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 6, 16, 0),
          child: Row(
            children: [
              Text(
                state.lastReadChapterIndex >= 0
                    ? '读到 第 ${state.lastReadChapterIndex + 1} 章'
                    : '未开始阅读',
                style: TextStyle(fontSize: 12, color: c.inkSoft),
              ),
              const Spacer(),
              IconButton(
                icon: Icon(state.isReorderingMode
                    ? Icons.check_rounded
                    : Icons.reorder_rounded),
                tooltip: state.isReorderingMode ? '完成重排' : '重排章节',
                color: state.isReorderingMode ? c.success : c.inkSoft,
                onPressed: onToggleReordering,
              ),
              IconButton(
                icon: Icon(Icons.search_rounded, size: 20, color: c.inkSoft),
                tooltip: '搜索章节内容',
                onPressed: onSearch,
              ),
              IconButton(
                icon: Icon(Icons.refresh_rounded, size: 20, color: c.inkSoft),
                tooltip: '刷新目录',
                onPressed: onRefresh,
              ),
            ],
          ),
        ),
        Expanded(
          child: state.chapters.isEmpty
              ? EmptyChaptersView(
                  novel: novel,
                  onCreateChapter: onCreateChapter,
                  onLoadFromSource: () =>
                      notifier.refreshChapters(forceRefresh: true),
                )
              : state.isReorderingMode
                  ? _buildReorderableChapterList(state, notifier)
                  : _buildNormalChapterList(state, notifier),
        ),
        if (!state.isReorderingMode &&
            state.chapters.isNotEmpty &&
            state.totalPages > 1)
          BookPagePagination(state: state, notifier: notifier),
      ],
    );
  }

  Widget _buildNormalChapterList(
      ChapterListState state, ChapterListLogic notifier) {
    final pageChapters = _getCurrentPageChapters(state);

    return RefreshIndicator(
      onRefresh: () => notifier.refreshChapters(forceRefresh: true),
      child: ListView.builder(
        controller: scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: pageChapters.length,
        itemBuilder: (context, index) {
          final chapter = pageChapters[index];
          // 计算在全部章节中的实际索引
          final globalIndex =
              (state.currentPage - 1) * ChapterConstants.chaptersPerPage +
                  index;
          final isLastRead = globalIndex == state.lastReadChapterIndex;
          final isUserChapter = chapter.isUserInserted;

          return ChapterListItem(
            chapter: chapter,
            isLastRead: isLastRead,
            isUserChapter: isUserChapter,
            isCached: chapter.isCached,
            isRead: chapter.isRead,
            sideStoryCount: sideStoryCounts[chapter.url] ?? 0,
            markCount: markCounts[chapter.url] ?? 0,
            onSideStoryTap: () => onSideStoryTap(chapter),
            onTap: () => onChapterTap(chapter),
            onLongPress: () => onChapterLongPress(chapter),
            onInsert: () => onInsertChapter(globalIndex),
            onDelete: chapter.isUserInserted
                ? () => onDeleteChapter(chapter, globalIndex)
                : null,
          );
        },
      ),
    );
  }

  Widget _buildReorderableChapterList(
      ChapterListState state, ChapterListLogic notifier) {
    return ReorderableListView.builder(
      itemCount: state.chapters.length,
      onReorder: (oldIndex, newIndex) =>
          notifier.reorderChapters(oldIndex, newIndex),
      itemBuilder: (context, index) {
        final chapter = state.chapters[index];
        final isLastRead = index == state.lastReadChapterIndex;
        final isUserChapter = chapter.isUserInserted;

        return ReorderableChapterListItem(
          key: ValueKey(chapter.url),
          chapter: chapter,
          index: index,
          isLastRead: isLastRead,
          isUserChapter: isUserChapter,
          isCached: chapter.isCached,
          isRead: chapter.isRead,
        );
      },
    );
  }

  List<Chapter> _getCurrentPageChapters(ChapterListState state) {
    if (state.chapters.isEmpty) return [];

    // 修复：计算最大页数，确保 currentPage 不超过实际页数
    final maxPage =
        (state.chapters.length / ChapterConstants.chaptersPerPage).ceil();
    final currentPage = state.currentPage.clamp(1, maxPage);

    final startIndex = (currentPage - 1) * ChapterConstants.chaptersPerPage;
    final endIndex = (startIndex + ChapterConstants.chaptersPerPage)
        .clamp(0, state.chapters.length);

    // 防御性检查：确保 startIndex < endIndex
    if (startIndex >= endIndex) {
      return [];
    }

    return state.chapters.sublist(startIndex, endIndex);
  }
}
