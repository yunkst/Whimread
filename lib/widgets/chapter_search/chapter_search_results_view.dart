import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/chapter_search_providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../models/chapter.dart';
import '../../models/novel.dart';
import '../../models/search_result.dart';
import '../../screens/reader_screen.dart';
import '../../services/logger_service.dart';
import '../../utils/toast_utils.dart';
import '../highlighted_text.dart';

/// 章节搜索结果区（加载/初始/无结果/错误/结果列表）。
class ChapterSearchResultsView extends StatelessWidget {
  final Novel novel;
  final SearchStateData searchState;
  final AsyncValue<ChapterSearchResultSet> searchResultsAsync;
  final AsyncValue<List<Chapter>> chaptersAsync;

  const ChapterSearchResultsView({
    super.key,
    required this.novel,
    required this.searchState,
    required this.searchResultsAsync,
    required this.chaptersAsync,
  });

  /// 构建所有匹配项的高亮显示
  List<Widget> _buildMatchHighlights(
      BuildContext context, ChapterSearchResult result) {
    if (result.matchPositions.isEmpty) {
      // 仅标题命中：无正文片段可展示
      return const [];
    }

    return result.matchPositions.map((position) {
      final start = (position.start - 20).clamp(0, result.content.length);
      final end = (position.end + 20).clamp(0, result.content.length);
      var contextText = result.content.substring(start, end);

      if (start > 0) contextText = '...$contextText';
      if (end < result.content.length) contextText = '$contextText...';

      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: _SingleMatchHighlight(
          text: contextText,
          keywords: result.searchKeywords,
          style: AppTypography.bodyProse.copyWith(
            fontSize: 14,
            height: 1.4,
            color: context.appColors.ink,
          ),
        ),
      );
    }).toList();
  }

  Chapter? _findChapterByUrl(List<Chapter> chapters, String chapterUrl) {
    try {
      return chapters.firstWhere((chapter) => chapter.url == chapterUrl);
    } catch (e) {
      return null;
    }
  }

  void _openResult(
    BuildContext context,
    ChapterSearchResult result,
    List<Chapter> chapters,
  ) {
    final chapter = _findChapterByUrl(chapters, result.chapterUrl);
    if (chapter != null) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => ReaderScreen(
            novel: novel,
            chapter: chapter,
            chapters: chapters,
            searchResult: result,
          ),
        ),
      );
    } else {
      LoggerService.instance.e(
        '无法打开章节: Chapter not found for URL: ${result.chapterUrl}',
        category: LogCategory.database,
        tags: ['chapter', 'open', 'not-found'],
      );
      ToastUtils.show('无法打开该章节');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (searchState.isLoading) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              '正在搜索...',
              style: AppTypography.metaItalic.copyWith(
                color: context.appColors.inkSoft,
              ),
            ),
          ],
        ),
      );
    }

    if (!searchState.hasSearched) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.search,
              size: 64,
              color: context.appColors.inkSoft.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 16),
            Text(
              '输入关键词搜索章节内容',
              style: AppTypography.bodyProse.copyWith(
                fontSize: 16,
                color: context.appColors.inkSoft,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '支持搜索章节标题和内容',
              style: AppTypography.metaItalic.copyWith(
                color: context.appColors.inkSoft.withValues(alpha: 0.8),
              ),
            ),
            Text(
              '仅搜索已缓存（读过）的章节',
              style: AppTypography.metaItalic.copyWith(
                fontSize: 12,
                color: context.appColors.inkSoft.withValues(alpha: 0.6),
              ),
            ),
          ],
        ),
      );
    }

    return searchResultsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      data: (page) {
        final searchResults = page.results;
        if (searchResults.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.search_off,
                  size: 64,
                  color: context.appColors.inkSoft.withValues(alpha: 0.5),
                ),
                const SizedBox(height: 16),
                Text(
                  '未找到相关内容',
                  style: AppTypography.bodyProse.copyWith(
                    fontSize: 16,
                    color: context.appColors.inkSoft,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '尝试使用其他关键词',
                  style: AppTypography.metaItalic.copyWith(
                    color: context.appColors.inkSoft.withValues(alpha: 0.8),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '提示：可搜索章节标题或内容（仅已缓存章节）',
                  style: AppTypography.metaItalic.copyWith(
                    color: context.appColors.inkSoft.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          );
        }

        return chaptersAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          data: (chapters) {
            return Column(
              children: [
                if (page.truncated)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: context.appColors.paper,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: context.appColors.inkSoft.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      '命中章节较多，仅显示前 ${searchResults.length} 章，'
                      '可尝试更精确的关键词',
                      style: AppTypography.metaItalic.copyWith(
                        fontSize: 13,
                        color: context.appColors.inkSoft,
                      ),
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    itemCount: searchResults.length,
                    itemBuilder: (context, index) {
                      final result = searchResults[index];
                      return Card(
                        margin: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        elevation: 2,
                        child: ListTile(
                          title: Row(
                            children: [
                              if (result.chapterIndex >= 0) ...[
                                Text(
                                  result.chapterIndexText,
                                  style: AppTypography.metaItalic.copyWith(
                                    fontSize: 12,
                                    color: context.appColors.inkSoft,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              Expanded(
                                child: TitleHighlight(
                                  title: result.chapterTitle,
                                  keywords: result.searchKeywords,
                                  style: AppTypography.novelTitle.copyWith(
                                    fontSize: 16,
                                  ),
                                ),
                              ),
                              if (result.matchCount > 0)
                                Text(
                                  ' (${result.matchCount}处匹配)',
                                  style: AppTypography.metaItalic.copyWith(
                                    color: context.appColors.inkSoft,
                                  ),
                                )
                              else if (result.titleMatched)
                                Text(
                                  ' (标题匹配)',
                                  style: AppTypography.metaItalic.copyWith(
                                    color: context.appColors.inkSoft,
                                  ),
                                ),
                            ],
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ..._buildMatchHighlights(context, result),
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  '缓存于 ${result.cachedAt.toString().substring(0, 19).replaceAll('-', '/')}',
                                  style: AppTypography.metaItalic.copyWith(
                                    color: context.appColors.inkSoft
                                        .withValues(alpha: 0.8),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          onTap: () => _openResult(context, result, chapters),
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
          error: (error, stack) => Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 64,
                  color: context.appColors.error.withValues(alpha: 0.7),
                ),
                const SizedBox(height: 16),
                Text(
                  '加载章节列表失败',
                  style: AppTypography.bodyProse.copyWith(
                    fontSize: 16,
                    color: context.appColors.inkSoft,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  error.toString(),
                  style: AppTypography.metaItalic.copyWith(
                    color: context.appColors.inkSoft.withValues(alpha: 0.8),
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        );
      },
      error: (error, stack) {
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.error_outline,
                size: 64,
                color: context.appColors.error.withValues(alpha: 0.7),
              ),
              const SizedBox(height: 16),
              Text(
                '搜索失败',
                style: AppTypography.bodyProse.copyWith(
                  fontSize: 16,
                  color: context.appColors.inkSoft,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                error.toString(),
                style: AppTypography.metaItalic.copyWith(
                  color: context.appColors.inkSoft.withValues(alpha: 0.8),
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 单个匹配高亮组件
class _SingleMatchHighlight extends StatelessWidget {
  final String text;
  final List<String> keywords;
  final TextStyle? style;

  const _SingleMatchHighlight({
    required this.text,
    required this.keywords,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    return RichText(
      text: TextSpan(
        style: style,
        children: _buildHighlightedSpans(context),
      ),
    );
  }

  List<TextSpan> _buildHighlightedSpans(BuildContext context) {
    final List<TextSpan> spans = [];
    int currentIndex = 0;

    final List<MatchPosition> allMatches = [];
    for (final keyword in keywords) {
      if (keyword.isEmpty) continue;
      final pattern = RegExp(RegExp.escape(keyword), caseSensitive: false);
      for (final match in pattern.allMatches(text)) {
        allMatches.add(MatchPosition(
          start: match.start,
          end: match.end,
          matchedText: match.group(0) ?? '',
        ));
      }
    }

    allMatches.sort((a, b) => a.start.compareTo(b.start));

    for (final match in allMatches) {
      if (match.start > currentIndex) {
        spans.add(TextSpan(
          text: text.substring(currentIndex, match.start),
        ));
      }
      spans.add(TextSpan(
        text: text.substring(match.start, match.end),
        style: TextStyle(
          backgroundColor:
              Theme.of(context).colorScheme.primary.withValues(alpha: 0.3),
          fontWeight: FontWeight.bold,
        ),
      ));
      currentIndex = match.end;
    }

    if (currentIndex < text.length) {
      spans.add(TextSpan(
        text: text.substring(currentIndex),
      ));
    }

    return spans;
  }
}
