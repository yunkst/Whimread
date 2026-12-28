import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/novel.dart';
import '../core/providers/chapter_list_providers.dart';
import '../core/providers/database_providers.dart';
import '../core/providers/side_story_providers.dart';
import '../core/providers/reader_mark_signal_providers.dart';
import '../utils/toast_utils.dart';
import '../widgets/agent_chat/companion_panel.dart';
import '../core/theme/app_colors.dart';
import '../widgets/common/library_app_bar.dart';
import '../widgets/book_page/book_page_chapters_tab.dart';
import '../widgets/book_page/book_page_characters_tab.dart';
import '../widgets/book_page/book_page_settings_tab.dart';
import '../widgets/book_page/book_page_side_stories_tab.dart';
import '../widgets/book_page/book_page_interactions_tab.dart';
import '../widgets/book_page/book_page_hero.dart';
import '../widgets/book_page/book_page_overflow_menu.dart';
import '../widgets/book_page/book_page_shell_parts.dart';
import '../widgets/book_page/book_page_actions.dart';
import 'chapter_search_screen.dart';
import 'background_setting_screen.dart';
import 'character_list_screen.dart';
import 'outline_screen.dart';
import 'side_story_list_screen.dart';
import 'text_game/text_game_play_screen.dart';
import '../core/providers/reading_context_providers.dart';

/// 作品页（UI 2.0 P3 · design/ui-redesign-v4 02 作品屏）
///
/// 由章节列表页升级：书头 hero（封面/书名/作者/来源/进度/主按钮/AI 创作）
/// + 五页签（目录/人物/设定/番外/互动）。原章节列表的全部能力（分页/重排/
/// 插入/删除/搜索/番外徽标/返回主线）保留在「目录」页签。
///
/// 入口：书架长按菜单「书籍详情」、续读卡「书籍详情」、列表视图行尾 ⋯、
/// 番外列表卡片、WebView 添加成功、Agent 番外卡片、番外模式「返回主线」。
///
/// 所有状态管理通过 Riverpod Provider 完成
class BookPageScreen extends ConsumerStatefulWidget {
  final Novel novel;

  const BookPageScreen({
    super.key,
    required this.novel,
  });

  @override
  ConsumerState<BookPageScreen> createState() => _BookPageScreenState();
}

class _BookPageScreenState extends ConsumerState<BookPageScreen> {
  final ScrollController _scrollController = ScrollController();
  late Novel _novel;
  late final BookPageActions _actions;

  // 标记是否已经自动滚动到上次阅读位置
  bool _hasScrolledToLastRead = false;

  // 番外模式的锚点章标题（AppBar 副标题用；锚点已删除/解析失败为 null）
  String? _anchorChapterTitle;

  // 各章节挂载的番外数量（章节徽标数据源；build 中由 provider 刷新）
  Map<String, int> _sideStoryCounts = const {};

  /// 各章节批注数（chapterUrl → 数量；章节行角标数据源）
  Map<String, int> _markCounts = const {};

  /// 本书 bookshelf.id（互动页签按 sourceNovelId 过滤用）；
  /// 入口 Novel 未带 id 时按 URL 回查补齐。
  int? _novelId;

  /// 根 ProviderContainer：deactivate 清理阅读上下文时避免跨 dispose 使用 ref
  ProviderContainer? _container;

  @override
  void initState() {
    super.initState();
    _novel = widget.novel;
    _novelId = _novel.id;
    _actions = BookPageActions(
      context: context,
      ref: ref,
      readNovel: () => _novel,
      onNovelChanged: (novel) => setState(() => _novel = novel),
      onNovelIdResolved: (id) => setState(() => _novelId = id),
      scrollController: _scrollController,
    );
    unawaited(_actions.resolveNovelId());
    // 设置当前阅读上下文
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(readingContextProvider.notifier).state = ReadingContext(
        novelTitle: _novel.title,
        novelUrl: _novel.url,
      );
    });
    // 番外模式：解析锚点章标题（一次性 DB 读，custom:// 宿主不触网）
    _actions.resolveAnchorChapterTitle(
      (title) => setState(() => _anchorChapterTitle = title),
    );
  }

  @override
  void deactivate() {
    // 离开页面时清除 Agent 阅读上下文。
    //
    // 两难:
    // - 同步修改会触发 Riverpod "Tried to modify a provider while the
    //   widget tree was building"(deactivate 在 _InactiveElements 重建链
    //   中触发,属于 build 阶段);
    // - 直接 Future.microtask 又可能跨过 dispose,触发 Riverpod
    //   "_assertNotDisposed" 崩溃(Bad state: Cannot use "ref" after the
    //   widget was disposed)。
    //
    // 解法:Future.microtask 把修改推到 build 阶段之后 + mounted 兜底,
    // widget 已 dispose 时跳过(ref 已失效)。读取 mounted 不经过 ref,
    // 不会触发 _assertNotDisposed。
    // 用 build 期捕获的 ProviderContainer：微任务执行时 State 往往已
    // unmount（mounted==false），旧实现直接 return 导致清理从不生效。
    final container = _container;
    if (container != null) {
      Future.microtask(() {
        try {
          container.read(readingContextProvider.notifier).state =
              const ReadingContext();
        } catch (_) {
          // 根容器已销毁（应用退出）时忽略
        }
      });
    }
    super.deactivate();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// 监听预加载进度（直接放 build 内由 Riverpod 管理生命周期，移除原手写 flag）
  void _listenPreloadProgressInBuild() {
    ref.listen(
      preloadProgressByUrlProvider(_novel.url),
      (previous, next) {
        next.when(
          data: (update) {
            if (update.chapterUrl != null) {
              // 更新特定章节的缓存状态
              ref
                  .read(chapterListByUrlProvider(_novel.url).notifier)
                  .updateChapterCacheStatus(update.chapterUrl!, true);
            }
          },
          loading: () {},
          error: (_, __) {},
        );
      },
    );
  }

  /// 点击 hero 的「AI 创作」：同步阅读上下文并打开伴随面板
  void _openAiCreate() {
    ref.read(readingContextProvider.notifier).state = ReadingContext(
      novelTitle: _novel.title,
      novelUrl: _novel.url,
    );
    showCompanionPanel(context);
  }

  @override
  Widget build(BuildContext context) {
    _container ??= ProviderScope.containerOf(context, listen: false);
    // 预加载进度监听：直接放在 build 中，由 Riverpod 自动管理 listener 生命周期，
    // 不再使用手写 _hasSetupListener 标志位。
    _listenPreloadProgressInBuild();

    final state = ref.watch(chapterListByUrlProvider(_novel.url));
    final notifier = ref.read(chapterListByUrlProvider(_novel.url).notifier);

    // 本章番外徽标数据：番外创建/删除后 sideStorySignalProvider bump 自动重查
    final sideStoryCountsAsync = ref.watch(sideStoryCountsProvider(_novel.url));
    _sideStoryCounts = sideStoryCountsAsync.valueOrNull ?? const {};

    // 本章批注角标数据源（P2 划词标注，写路径 bump 信号自动重查）
    _markCounts =
        ref.watch(readerMarkCountByChapterProvider(_novel.url)).valueOrNull ??
            const {};

    // 首次加载完成时，自动滚动到上次阅读位置（通过 ref.listen 副作用驱动，
    // 不在 build 体内直接写 _hasScrolledToLastRead + 调度 postFrameCallback）
    ref.listen(chapterListByUrlProvider(_novel.url), (previous, next) {
      if (!_hasScrolledToLastRead &&
          next.chapters.isNotEmpty &&
          next.lastReadChapterIndex >= 0) {
        _hasScrolledToLastRead = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _actions.scrollToLastReadChapter();
        });
      }
    });

    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: LibraryAppBar(
          title: _novel.title,
          subtitle: _novel.isSideStory
              ? '番外 · 挂载于「${_anchorChapterTitle ?? '原章节已移除'}」'
              : null,
          brandMark: _novel.isSideStory ? '番' : '卷',
          actions: [
            if (_novel.isSideStory)
              BookPageBackToMainButton(onPressed: _goBackToMainNovel),
            BookPageOverflowMenu(
              isInBookshelf: state.isInBookshelf,
              isCustomNovel: _novel.url.startsWith('custom://'),
              onToggleBookshelf: () => _actions.toggleBookshelf(notifier),
              onClearCache: () => _actions.showClearCacheDialog(notifier),
              onRefresh: _actions.refreshChaptersFromSource,
              onEditTitle: _actions.editTitle,
              onSetCover: _actions.setCover,
            ),
          ],
        ),
        body: state.isLoading
            ? const Center(child: CircularProgressIndicator())
            : state.errorMessage.isNotEmpty
                ? BookPageErrorView(
                    errorMessage: state.errorMessage,
                    onRetry: () => notifier.refreshChapters(forceRefresh: true),
                  )
                : Column(
                    children: [
                      BookPageHero(
                        novel: _novel,
                        state: state,
                        onContinueReading: () =>
                            _actions.continueReadingFromBookPage(
                          state.chapters,
                          state.lastReadChapterIndex,
                        ),
                        onOpenAiCreate: _openAiCreate,
                      ),
                      Divider(height: 1, color: context.appColors.line),
                      const BookPageTabBar(),
                      Expanded(
                        child: TabBarView(
                          children: [
                            BookPageChaptersTab(
                              novel: _novel,
                              state: state,
                              notifier: notifier,
                              scrollController: _scrollController,
                              sideStoryCounts: _sideStoryCounts,
                              markCounts: _markCounts,
                              onToggleReordering: () {
                                final wasReordering = state.isReorderingMode;
                                notifier.toggleReorderingMode();
                                if (wasReordering) {
                                  ToastUtils.show('已退出重排模式');
                                }
                              },
                              onSearch: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      ChapterSearchScreen(novel: _novel),
                                ),
                              ),
                              onRefresh: _actions.refreshChaptersFromSource,
                              onCreateChapter: () =>
                                  _actions.showInsertChapterDialog(0),
                              onChapterTap: (chapter) =>
                                  _actions.navigateToReader(chapter, state),
                              onSideStoryTap: _actions.openChapterSideStories,
                              onChapterLongPress: (_) => ref
                                  .read(chapterListByUrlProvider(_novel.url)
                                      .notifier)
                                  .toggleReorderingMode(),
                              onInsertChapter: _actions.showInsertChapterDialog,
                              onDeleteChapter: (chapter, _) =>
                                  _actions.showDeleteChapterDialog(chapter),
                            ),
                            BookPageCharactersTab(
                              novel: _novel,
                              onManageCharacters: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      CharacterListScreen(novel: _novel),
                                ),
                              ),
                            ),
                            BookPageSettingsTab(
                              onOpenOutline: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => OutlineScreen(novel: _novel),
                                ),
                              ),
                              onOpenBackground: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      BackgroundSettingScreen(novel: _novel),
                                ),
                              ),
                            ),
                            BookPageSideStoriesTab(
                              isOriginal: _novel.url.startsWith('custom://'),
                              sideStoryCount: _sideStoryCounts.values
                                  .fold<int>(0, (sum, count) => sum + count),
                              onOpenSideStories: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      SideStoryListScreen(novel: _novel),
                                ),
                              ),
                            ),
                            BookPageInteractionsTab(
                              novelId: _novelId ?? _novel.id,
                              onOpenGame: (gameId) => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      TextGamePlayScreen(gameId: gameId),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }

  /// 番外目录页跳回宿主小说的目录页
  Future<void> _goBackToMainNovel() async {
    final anchorUrl = _novel.anchorNovelUrl;
    if (anchorUrl == null) return;
    try {
      final mainNovel =
          await ref.read(novelRepositoryProvider).getNovelByUrl(anchorUrl);
      if (!mounted) return;
      if (mainNovel == null) {
        ToastUtils.show('宿主小说不存在（可能已删除）');
        return;
      }
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => BookPageScreen(novel: mainNovel),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ToastUtils.show('返回主线失败: $e');
    }
  }
}
