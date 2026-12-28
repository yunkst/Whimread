import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers/chapter_search_providers.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../models/novel.dart';
import '../models/search_result.dart';
import '../services/logger_service.dart';
import '../utils/error_helper.dart';
import '../widgets/chapter_search/chapter_search_results_view.dart';

/// 章节搜索页面 - Riverpod 版本
///
/// 支持在小说章节内容中搜索关键词；结果渲染拆在
/// [ChapterSearchResultsView]。
class ChapterSearchScreen extends ConsumerStatefulWidget {
  final Novel novel;

  const ChapterSearchScreen({
    super.key,
    required this.novel,
  });

  @override
  ConsumerState<ChapterSearchScreen> createState() =>
      _ChapterSearchScreenState();
}

class _ChapterSearchScreenState extends ConsumerState<ChapterSearchScreen> {
  final TextEditingController _searchController = TextEditingController();
  Object? _reportedSearchError;

  @override
  void initState() {
    super.initState();

    // 设置 Novel 参数（延迟到帧构建完成后，避免在 widget 树构建期间修改 provider）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(novelParamProvider.notifier).setNovel(widget.novel);
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _performSearch(String keyword) async {
    if (keyword.trim().isEmpty) {
      LoggerService.instance.i(
        '搜索关键词为空，清除搜索状态',
        category: LogCategory.ui,
        tags: ['search', 'chapter', 'clear'],
      );
      ref.read(searchQueryProvider.notifier).clear();
      ref.read(searchStateProvider.notifier).reset();
      return;
    }

    LoggerService.instance.i(
      '开始章节搜索: "$keyword"',
      category: LogCategory.ui,
      tags: ['search', 'chapter', 'start'],
    );

    // 先建立 loading/hasSearched 状态，再触发查询。缓存命中时 Future 可能
    // 同步完成；若先更新 query，listener 会在 isLoading 仍为 false 时消费
    // 结果，随后 loading 永远无法被清除。
    ref.read(searchStateProvider.notifier).setHasSearched(true);
    ref.read(searchStateProvider.notifier).setIsLoading(true);
    _reportedSearchError = null;
    ref.read(searchQueryProvider.notifier).update(keyword);

    LoggerService.instance.d(
      '搜索状态已更新: isLoading=true, hasSearched=true',
      category: LogCategory.ui,
      tags: ['search', 'state'],
    );
  }

  void _clearSearch() {
    LoggerService.instance.i(
      '清除搜索',
      category: LogCategory.ui,
      tags: ['search', 'chapter', 'clear'],
    );

    _searchController.clear();
    _reportedSearchError = null;
    ref.read(searchQueryProvider.notifier).clear();
    ref.read(searchStateProvider.notifier).reset();
  }

  @override
  Widget build(BuildContext context) {
    final searchState = ref.watch(searchStateProvider);
    final searchResultsAsync = ref.watch(searchResultsProvider);
    final chaptersAsync = ref.watch(chaptersListProvider);

    ref.listen<AsyncValue<ChapterSearchResultSet>>(
      searchResultsProvider,
      (previous, next) {
        // AsyncLoading 可能携带上一次查询的 value；它不是本次搜索完成。
        if (next is AsyncLoading<ChapterSearchResultSet>) return;
        if (ref.read(searchStateProvider).isLoading) {
          if (next.hasValue || next.hasError) {
            LoggerService.instance.i(
              '章节搜索完成，清除loading状态',
              category: LogCategory.ui,
              tags: ['search', 'chapter', 'complete'],
            );

            if (next.hasError) {
              final error = next.error;
              LoggerService.instance.e(
                '章节搜索失败: $error',
                stackTrace: next.stackTrace?.toString(),
                category: LogCategory.ui,
                tags: ['search', 'chapter', 'error'],
              );
              if (!identical(_reportedSearchError, error)) {
                _reportedSearchError = error;
                if (mounted) {
                  ErrorHelper.showErrorWithLog(
                    context,
                    '搜索失败',
                    error: error,
                    stackTrace: next.stackTrace,
                    category: LogCategory.ui,
                    tags: ['chapter', 'search', 'failed'],
                  );
                }
              }
            } else if (next.value != null) {
              LoggerService.instance.i(
                '章节搜索成功，找到 ${next.value!.results.length} 个结果',
                category: LogCategory.ui,
                tags: ['search', 'chapter', 'success'],
              );
            }

            ref.read(searchStateProvider.notifier).setIsLoading(false);
          }
        }
      },
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '搜索章节内容',
          style: AppTypography.chapterTitle.copyWith(fontSize: 18),
        ),
        actions: [
          if (searchState.hasSearched)
            IconButton(
              icon: const Icon(Icons.clear),
              onPressed: _clearSearch,
              tooltip: '清除搜索',
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: '搜索 ${widget.novel.title} 的章节内容...',
                hintStyle: TextStyle(color: context.appColors.inkSoft),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        tooltip: '清空输入',
                        onPressed: () {
                          _searchController.clear();
                        },
                      )
                    : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                filled: true,
                fillColor: context.appColors.paper,
              ),
              style: AppTypography.bodyProse.copyWith(
                fontSize: 15,
                height: 1.4,
                color: context.appColors.ink,
              ),
              onSubmitted: _performSearch,
            ),
          ),
          Expanded(
            child: ChapterSearchResultsView(
              novel: widget.novel,
              searchState: searchState,
              searchResultsAsync: searchResultsAsync,
              chaptersAsync: chaptersAsync,
            ),
          ),
        ],
      ),
    );
  }
}
