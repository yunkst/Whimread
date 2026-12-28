import 'package:flutter/material.dart';

import '../../controllers/reader_paged_session.dart';
import '../../core/providers/reader_state_providers.dart';
import '../../core/theme/reader_palette.dart';
import '../../models/reader_display_settings.dart';
import '../../models/reader_mark.dart';
import '../../models/search_result.dart';
import 'reader_page_view.dart';

/// 分页 surface：组合 ReaderPageView 与分页会话控制器。
///
/// 只负责视图装配与回调转发；页列表/动画在 ReaderPageView，跨章预取在
/// ReaderPagedBook，屏幕级状态/落库在 ReaderPagedSessionController。
class ReaderPagedSurface extends StatelessWidget {
  final ChapterContentState contentState;
  final ReaderDisplaySettings settings;
  final ReaderBackground palette;
  final bool forceLoading;
  final String currentChapterUrl;
  final int currentChapterIndex;
  final int totalChapters;
  final ReaderPagedRenderSnapshot snapshot;
  final bool tapToTurnPages;
  final ChapterSearchResult? searchResult;
  final ReaderPageViewController pageController;
  final ReaderPagedSessionController session;

  /// 全量章节标注（按章节 URL）；本 surface 只取当前渲染章。
  final Map<String, List<ReaderMark>> marksByChapter;

  final ({
    String chapterUrl,
    int paragraphIndex,
    int start,
    int end,
    String text,
  })? activeSelection;

  final ValueChanged<ReaderPageLayoutMetrics>? onLayoutMetricsChanged;
  final VoidCallback? onInitialAnchorApplied;
  final void Function(String chapterUrl, int page)? onPageSettled;
  final VoidCallback onCenterTap;
  final void Function(ReaderBoundaryTarget target, int pageIndex)?
      onBoundarySettled;
  final ValueChanged<int>? onBoundaryEdge;
  final void Function(String chapterUrl, int paragraphIndex, String paragraph,
      int charOffset, Offset globalPosition)? onSentenceLongPress;
  final void Function(ReaderMark mark, Offset globalPosition)? onMarkTap;

  const ReaderPagedSurface({
    super.key,
    required this.contentState,
    required this.settings,
    required this.palette,
    required this.forceLoading,
    required this.currentChapterUrl,
    required this.currentChapterIndex,
    required this.totalChapters,
    required this.snapshot,
    required this.tapToTurnPages,
    required this.searchResult,
    required this.pageController,
    required this.session,
    required this.marksByChapter,
    required this.activeSelection,
    required this.onLayoutMetricsChanged,
    required this.onInitialAnchorApplied,
    required this.onPageSettled,
    required this.onCenterTap,
    required this.onBoundarySettled,
    required this.onBoundaryEdge,
    required this.onSentenceLongPress,
    required this.onMarkTap,
  });

  Map<int, List<ReaderMark>> _marksFor(String chapterUrl) {
    final List<ReaderMark> list =
        marksByChapter[chapterUrl] ?? const <ReaderMark>[];
    if (list.isEmpty) return const {};
    final Map<int, List<ReaderMark>> map = <int, List<ReaderMark>>{};
    for (final ReaderMark m in list) {
      (map[m.paragraphIndex] ??= []).add(m);
    }
    return map;
  }

  @override
  Widget build(BuildContext context) {
    final String pageChapterKey = snapshot.chapterKey;
    final List<String> pageParagraphs = snapshot.paragraphs;
    return ReaderPageView(
      rawParagraphs: pageParagraphs,
      settings: settings,
      palette: palette,
      pageInsets: EdgeInsets.fromLTRB(
        settings.pageMargin,
        MediaQuery.paddingOf(context).top + 52,
        settings.pageMargin,
        64,
      ),
      chapterKey: pageChapterKey,
      initialAnchor: session.initialAnchor,
      onInitialAnchorApplied: onInitialAnchorApplied,
      onPagesReady: (pageCount) {
        session.handlePagesReady(
          pageChapterKey: pageChapterKey,
          pageCount: pageCount,
          isLoading: contentState.isLoading,
          contentState: contentState,
          searchResult: searchResult,
        );
      },
      onPageSettled: (page) => onPageSettled?.call(pageChapterKey, page),
      onLayoutMetricsChanged: onLayoutMetricsChanged,
      onCenterTap: onCenterTap,
      tapToTurnPages: tapToTurnPages,
      canRequestChapterBoundary: session.hasBoundary,
      peekChapterBoundary: session.peekBoundary,
      resolveChapterBoundary: session.resolveBoundary,
      onChapterBoundarySettled: onBoundarySettled,
      onChapterBoundaryEdge: onBoundaryEdge,
      onSentenceLongPress: (paragraphIndex, charOffset, globalPos) {
        if (paragraphIndex < 0 || paragraphIndex >= pageParagraphs.length) {
          return;
        }
        onSentenceLongPress?.call(
          pageChapterKey,
          paragraphIndex,
          pageParagraphs[paragraphIndex],
          charOffset,
          globalPos,
        );
      },
      activeSelection: activeSelection == null ||
              activeSelection!.chapterUrl != pageChapterKey
          ? null
          : (
              paragraphIndex: activeSelection!.paragraphIndex,
              start: activeSelection!.start,
              end: activeSelection!.end,
            ),
      selectionColor: palette.selectionColor,
      marksByChapter: _marksFor(pageChapterKey),
      markHighlightColor: palette.highlightColor,
      onMarkTap: onMarkTap,
      chapterIndex: snapshot.chapterIndex,
      totalChapters: totalChapters,
      controller: pageController,
    );
  }
}
