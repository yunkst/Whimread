import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/novel.dart';
import '../models/chapter.dart';
import '../core/providers/chapter_list_providers.dart';
import '../core/providers/chapter_mutation_provider.dart';
import '../core/providers/database_providers.dart';
import '../core/providers/side_story_providers.dart';
import '../core/providers/reader_mark_signal_providers.dart';
import '../core/providers/character_providers.dart';
import '../core/providers/text_game_providers.dart';
import '../core/providers/bookshelf_mutation_provider.dart';
import '../utils/error_helper.dart';
import '../services/logger_service.dart';
import '../dialogs/novel_edit_dialog.dart';
import '../services/image_picker_service.dart';
import '../services/media/media_proxy.dart';
import '../services/media/media_types.dart';
import '../widgets/novel/novel_cover.dart';
import '../widgets/agent_chat/companion_panel.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../widgets/chapter_list/chapter_list_item.dart';
import '../widgets/chapter_list/reorderable_chapter_item.dart';
import '../widgets/chapter_list/empty_chapters_view.dart';
import '../constants/chapter_constants.dart';
import '../utils/toast_utils.dart';
import '../widgets/common/confirm_dialog.dart';
import '../widgets/common/library_app_bar.dart';
import 'reader_screen.dart';
import 'chapter_search_screen.dart';
import 'background_setting_screen.dart';
import 'character_list_screen.dart';
import 'outline_screen.dart';
import 'insert_chapter_screen.dart';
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

  Future<void> _resolveNovelId() async {
    if (_novelId != null) return;
    if (widget.novel.id != null) {
      _novelId = widget.novel.id;
      return;
    }
    try {
      final novel = await ref
          .read(novelRepositoryProvider)
          .getNovelByUrl(widget.novel.url);
      if (mounted && novel?.id != null) {
        setState(() => _novelId = novel!.id);
      }
    } catch (_) {
      // 查不到 id 时互动页签保持空态，不影响其余功能
    }
  }

  @override
  void initState() {
    super.initState();
    _novelId = widget.novel.id;
    unawaited(_resolveNovelId());
    // 设置当前阅读上下文
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(readingContextProvider.notifier).state = ReadingContext(
        novelTitle: widget.novel.title,
        novelUrl: widget.novel.url,
      );
    });
    // 番外模式：解析锚点章标题（一次性 DB 读，custom:// 宿主不触网）
    _resolveAnchorChapterTitle();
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
      preloadProgressProvider(widget.novel),
      (previous, next) {
        next.when(
          data: (update) {
            if (update.chapterUrl != null) {
              // 更新特定章节的缓存状态
              ref
                  .read(chapterListProvider(widget.novel).notifier)
                  .updateChapterCacheStatus(update.chapterUrl!, true);
            }
          },
          loading: () {},
          error: (_, __) {},
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    _container ??= ProviderScope.containerOf(context, listen: false);
    // 预加载进度监听：直接放在 build 中，由 Riverpod 自动管理 listener 生命周期，
    // 不再使用手写 _hasSetupListener 标志位。
    _listenPreloadProgressInBuild();

    final state = ref.watch(chapterListProvider(widget.novel));
    final notifier = ref.read(chapterListProvider(widget.novel).notifier);

    // 本章番外徽标数据：番外创建/删除后 sideStorySignalProvider bump 自动重查
    final sideStoryCountsAsync =
        ref.watch(sideStoryCountsProvider(widget.novel.url));
    _sideStoryCounts = sideStoryCountsAsync.valueOrNull ?? const {};

    // 本章批注角标数据源（P2 划词标注，写路径 bump 信号自动重查）
    _markCounts = ref
            .watch(readerMarkCountByChapterProvider(widget.novel.url))
            .valueOrNull ??
        const {};

    // 首次加载完成时，自动滚动到上次阅读位置（通过 ref.listen 副作用驱动，
    // 不在 build 体内直接写 _hasScrolledToLastRead + 调度 postFrameCallback）
    ref.listen(chapterListProvider(widget.novel), (previous, next) {
      if (!_hasScrolledToLastRead &&
          next.chapters.isNotEmpty &&
          next.lastReadChapterIndex >= 0) {
        _hasScrolledToLastRead = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _scrollToLastReadChapter();
        });
      }
    });

    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: LibraryAppBar(
          title: widget.novel.title,
          subtitle: widget.novel.isSideStory
              ? '番外 · 挂载于「${_anchorChapterTitle ?? '原章节已移除'}」'
              : null,
          brandMark: widget.novel.isSideStory ? '番' : '卷',
          actions: [
            if (widget.novel.isSideStory) _buildBackToMainButton(),
            _buildOverflowMenu(state, notifier),
          ],
        ),
        body: state.isLoading
            ? const Center(child: CircularProgressIndicator())
            : state.errorMessage.isNotEmpty
                ? _buildErrorView(state, notifier)
                : Column(
                    children: [
                      _buildHero(state),
                      Divider(height: 1, color: context.appColors.line),
                      _buildPageTabBar(context),
                      Expanded(
                        child: TabBarView(
                          children: [
                            _buildChaptersTab(state, notifier),
                            _buildCharactersTab(),
                            _buildSettingsTab(context),
                            _buildSideStoriesTab(context),
                            _buildInteractionsTab(),
                          ],
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }

  /// 书头 hero：92px 封面 + 书名 + 作者/来源 tag + 章数进度 + 主按钮/AI 创作
  Widget _buildHero(ChapterListState state) {
    final c = context.appColors;
    final novel = widget.novel;
    final bool isOriginal = novel.url.startsWith('custom://');
    final int total = state.chapters.length;
    // 以目录 provider 的最新进度为准（阅读返回后 reloadLastReadChapter
    // 只更新 state；此前读 widget.novel 旧快照导致 hero 进度/按钮不更新）。
    final int lastRead = state.lastReadChapterIndex;
    final double percent = total > 0 && lastRead >= 0
        ? ((lastRead + 1) / total).clamp(0.0, 1.0)
        : 0.0;

    final String primaryLabel;
    if (lastRead < 0) {
      primaryLabel = '开始阅读';
    } else if (percent >= 1) {
      primaryLabel = '重读开头';
    } else {
      primaryLabel = '继续阅读 · 第 ${lastRead + 1} 章';
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 92,
                child: AspectRatio(
                  aspectRatio: 3 / 4,
                  child: NovelCover(
                    novel: novel,
                    width: 92,
                    isOriginal: isOriginal,
                  ),
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      novel.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.head
                          .copyWith(fontSize: 23, color: c.ink),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            novel.author,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: c.inkSoft),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 1),
                          decoration: BoxDecoration(
                            color: isOriginal ? c.accent2 : Colors.transparent,
                            borderRadius: BorderRadius.circular(999),
                            border:
                                isOriginal ? null : Border.all(color: c.line2),
                          ),
                          child: Text(
                            isOriginal ? '原创' : '站点',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: isOriginal ? c.surface : c.inkSoft,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '$total 章'
                      '${lastRead >= 0 ? ' · 读到 第 ${lastRead + 1} 章' : ''}',
                      style: TextStyle(fontSize: 12, color: c.inkSoft),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: SizedBox(
              height: 4,
              child: Stack(
                children: [
                  Container(color: c.surface3),
                  FractionallySizedBox(
                    widthFactor: percent,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient:
                            LinearGradient(colors: [c.accent2, c.agentAccent]),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text('${(percent * 100).round()}%',
                  style: TextStyle(
                      fontSize: 11,
                      color: c.inkSoft,
                      fontFeatures: const [FontFeature.tabularFigures()])),
              const Spacer(),
              Text('已缓存 ${state.cachedCount} / $total 章',
                  style: TextStyle(fontSize: 11, color: c.inkSoft)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Material(
                  color: c.ink,
                  borderRadius: BorderRadius.circular(999),
                  child: InkWell(
                    onTap: () =>
                        _continueReadingFromBookPage(state.chapters, lastRead),
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 44),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                      alignment: Alignment.center,
                      child: Text(
                        primaryLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: c.surface),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Material(
                color: c.accent2.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(999),
                child: InkWell(
                  onTap: () {
                    ref.read(readingContextProvider.notifier).state =
                        ReadingContext(
                      novelTitle: novel.title,
                      novelUrl: novel.url,
                    );
                    showCompanionPanel(context);
                  },
                  customBorder: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 11),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.auto_awesome,
                            size: 15, color: c.agentAccent),
                        const SizedBox(width: 6),
                        Text('AI 创作',
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: c.agentAccent)),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
        ],
      ),
    );
  }

  /// 主按钮：进阅读器（无记录第一章，有记录续读）
  Future<void> _continueReadingFromBookPage(
      List<Chapter> chapters, int lastRead) async {
    if (chapters.isEmpty) {
      if (mounted) ToastUtils.showWarning('章节列表为空', context: context);
      return;
    }
    int index = lastRead;
    if (index < 0 || index >= chapters.length) index = 0;
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ReaderScreen(
          novel: widget.novel,
          chapter: chapters[index],
          chapters: chapters,
        ),
      ),
    );
    if (mounted) {
      await ref
          .read(chapterListProvider(widget.novel).notifier)
          .reloadLastReadChapter();
      await ref
          .read(chapterListProvider(widget.novel).notifier)
          .refreshCacheStatus();
    }
  }

  /// 页签行：目录 / 人物 / 设定 / 番外 / 互动（选中 3px 琥珀下划线）
  Widget _buildPageTabBar(BuildContext context) {
    final c = context.appColors;
    return TabBar(
      labelColor: c.ink,
      unselectedLabelColor: c.inkSoft,
      labelStyle: AppTypography.label
          .copyWith(fontSize: 15, fontWeight: FontWeight.w600),
      unselectedLabelStyle: AppTypography.label.copyWith(fontSize: 15),
      indicatorColor: c.accent2,
      indicatorWeight: 3,
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: Colors.transparent,
      tabs: const [
        Tab(text: '目录'),
        Tab(text: '人物'),
        Tab(text: '设定'),
        Tab(text: '番外'),
        Tab(text: '互动'),
      ],
    );
  }

  /// 目录页签：工具行（重排/搜索/刷新 + 读到第 N 章）+ 章节列表 + 分页栏
  Widget _buildChaptersTab(ChapterListState state, ChapterList notifier) {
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
                onPressed: () {
                  final bool wasReordering = state.isReorderingMode;
                  notifier.toggleReorderingMode();
                  if (wasReordering) ToastUtils.show('已退出重排模式');
                },
              ),
              IconButton(
                icon: Icon(Icons.search_rounded, size: 20, color: c.inkSoft),
                tooltip: '搜索章节内容',
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) =>
                        ChapterSearchScreen(novel: widget.novel),
                  ),
                ),
              ),
              IconButton(
                icon: Icon(Icons.refresh_rounded, size: 20, color: c.inkSoft),
                tooltip: '刷新目录',
                onPressed: _refreshChaptersFromSource,
              ),
            ],
          ),
        ),
        Expanded(
          child: state.chapters.isEmpty
              ? EmptyChaptersView(
                  novel: widget.novel,
                  onCreateChapter: () => _showInsertChapterDialog(0),
                  onLoadFromSource: () =>
                      notifier.refreshChapters(forceRefresh: true),
                )
              : state.isReorderingMode
                  ? _buildReorderableChapterList(state, notifier)
                  : _buildNormalChapterList(state),
        ),
        if (!state.isReorderingMode &&
            state.chapters.isNotEmpty &&
            state.totalPages > 1)
          _buildPaginationControl(state, notifier),
      ],
    );
  }

  /// 人物页签：人物卡网格（简版）+ 管理入口
  Widget _buildCharactersTab() {
    final c = context.appColors;
    final charactersAsync = ref.watch(characterListProvider(widget.novel.url));
    return Column(
      children: [
        Expanded(
          child: charactersAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(
                child: Text('加载失败: $e',
                    style: TextStyle(fontSize: 13, color: c.inkSoft))),
            data: (characters) {
              if (characters.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.people_outline, size: 36, color: c.inkSoft),
                      const SizedBox(height: 10),
                      Text('还没有人物卡',
                          style: TextStyle(fontSize: 14, color: c.ink)),
                      const SizedBox(height: 4),
                      Text('让 AI 读完全书，自动梳理人物、别名与关系。',
                          style: TextStyle(fontSize: 12, color: c.inkSoft)),
                    ],
                  ),
                );
              }
              return GridView.builder(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 20),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 1.5,
                ),
                itemCount: characters.length,
                itemBuilder: (context, index) {
                  final ch = characters[index];
                  return Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: c.line),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(ch.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: c.ink)),
                        const SizedBox(height: 4),
                        Text(
                          [
                            if (ch.gender != null && ch.gender!.isNotEmpty)
                              ch.gender!,
                            if (ch.age != null) '${ch.age} 岁',
                            if (ch.occupation != null &&
                                ch.occupation!.isNotEmpty)
                              ch.occupation!,
                          ].where((s) => s.isNotEmpty).join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: c.inkSoft),
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 14),
            child: SizedBox(
              height: 40,
              child: OutlinedButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) =>
                        CharacterListScreen(novel: widget.novel),
                  ),
                ),
                icon: Icon(Icons.people_outline, size: 16, color: c.ink),
                label:
                    Text('管理人物卡', style: TextStyle(fontSize: 13, color: c.ink)),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: c.line2),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 设定页签：大纲 / 背景设定 条目（点击进现有编辑页）
  Widget _buildSettingsTab(BuildContext context) {
    final c = context.appColors;
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 20),
      children: [
        _settingEntry(
          icon: Icons.layers_rounded,
          title: '大纲',
          subtitle: '章节梗概与情节走向',
          c: c,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => OutlineScreen(novel: widget.novel),
            ),
          ),
        ),
        const SizedBox(height: 12),
        _settingEntry(
          icon: Icons.sticky_note_2_outlined,
          title: '背景设定',
          subtitle: '地点、器物与事件',
          c: c,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) =>
                  BackgroundSettingScreen(novel: widget.novel),
            ),
          ),
        ),
      ],
    );
  }

  Widget _settingEntry({
    required IconData icon,
    required String title,
    required String subtitle,
    required AppColors c,
    required VoidCallback onTap,
  }) {
    return Material(
      color: c.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.line),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: c.surface2,
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 20, color: c.accent2),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: c.ink)),
                    Text(subtitle,
                        style: TextStyle(fontSize: 12, color: c.inkSoft)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 20, color: c.inkSoft),
            ],
          ),
        ),
      ),
    );
  }

  /// 番外页签：番外列表入口 + AI 写番外引导
  Widget _buildSideStoriesTab(BuildContext context) {
    final c = context.appColors;
    final bool isOriginal = widget.novel.url.startsWith('custom://');
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.auto_stories_rounded, size: 36, color: c.inkSoft),
          const SizedBox(height: 10),
          Text(isOriginal ? '沿着原作时间线，写一个支线故事' : '还没有番外',
              style: TextStyle(fontSize: 14, color: c.ink)),
          const SizedBox(height: 4),
          Text(
            isOriginal
                ? '选定一章作为锚点，让 AI 展开番外。'
                : '选定一章作为锚点，让 AI 沿着原作的时间线写一个支线故事。',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: c.inkSoft),
          ),
          const SizedBox(height: 14),
          Material(
            color: c.accent2.withValues(alpha: 0.13),
            borderRadius: BorderRadius.circular(999),
            child: InkWell(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) =>
                      SideStoryListScreen(novel: widget.novel),
                ),
              ),
              borderRadius: BorderRadius.circular(999),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Text('番外列表',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: c.agentAccent)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 互动页签：本书文字游戏
  Widget _buildInteractionsTab() {
    final c = context.appColors;
    final gamesState = ref.watch(textGamesProvider);
    final int? novelId = _novelId ?? widget.novel.id;
    final mine = gamesState.games
        .where((g) =>
            novelId != null &&
            g.sourceNovelId != null &&
            g.sourceNovelId == novelId)
        .toList();
    if (mine.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.videogame_asset_outlined, size: 36, color: c.inkSoft),
            const SizedBox(height: 10),
            Text('还没有基于本书的文字游戏', style: TextStyle(fontSize: 14, color: c.ink)),
            const SizedBox(height: 4),
            Text('到「文字游戏」页创建一个，把这本书玩起来。',
                style: TextStyle(fontSize: 12, color: c.inkSoft)),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 20),
      itemCount: mine.length,
      itemBuilder: (context, index) {
        final g = mine[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Material(
            color: c.surface,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: g.id == null
                  ? null
                  : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              TextGamePlayScreen(gameId: g.id!),
                        ),
                      ),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: c.line),
                ),
                child: Row(
                  children: [
                    Icon(Icons.videogame_asset_outlined,
                        size: 22, color: c.accent2),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(g.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: c.ink)),
                          Text('文字游戏 · 点击继续游玩',
                              style: TextStyle(fontSize: 12, color: c.inkSoft)),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, size: 20, color: c.inkSoft),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 作品页 ⋯ 菜单：加入/移出书架 / 刷新章节 / 清除缓存 / 编辑书名 / 设置封面
  Widget _buildOverflowMenu(
    ChapterListState state,
    ChapterList notifier,
  ) {
    final isCustomNovel = widget.novel.url.startsWith('custom://');
    return PopupMenuButton<String>(
      onSelected: (value) {
        switch (value) {
          case 'toggle_bookshelf':
            _handleToggleBookshelf(notifier);
            break;
          case 'clear_cache':
            _showClearCacheDialog(notifier);
            break;
          case 'refresh':
            _refreshChaptersFromSource();
            break;
          case 'edit_title':
            _editTitleOnBookPage();
            break;
          case 'set_cover':
            _setCoverOnBookPage();
            break;
        }
      },
      itemBuilder: (context) {
        return [
          PopupMenuItem(
            value: 'toggle_bookshelf',
            child: Row(children: [
              Icon(
                  state.isInBookshelf ? Icons.bookmark : Icons.bookmark_border),
              const SizedBox(width: 8),
              Text(state.isInBookshelf ? '移出书架' : '加入书架'),
            ]),
          ),
          if (!isCustomNovel)
            const PopupMenuItem(
              value: 'refresh',
              child: Row(children: [
                Icon(Icons.refresh),
                SizedBox(width: 8),
                Text('刷新章节'),
              ]),
            ),
          const PopupMenuItem(
            value: 'clear_cache',
            child: Row(children: [
              Icon(Icons.clear_all),
              SizedBox(width: 8),
              Text('清除缓存'),
            ]),
          ),
          const PopupMenuItem(
            value: 'edit_title',
            child: Row(children: [
              Icon(Icons.edit_outlined),
              SizedBox(width: 8),
              Text('编辑书名'),
            ]),
          ),
          const PopupMenuItem(
            value: 'set_cover',
            child: Row(children: [
              Icon(Icons.image_outlined),
              SizedBox(width: 8),
              Text('设置封面'),
            ]),
          ),
        ];
      },
    );
  }

  /// 编辑书名（作品页 ⋯）
  Future<void> _editTitleOnBookPage() async {
    await NovelEditDialog.show(
      context: context,
      originalTitle: widget.novel.title,
      onConfirm: (newTitle) async {
        try {
          await ref
              .read(bookshelfMutationProvider.notifier)
              .updateTitle(widget.novel.url, newTitle);
          if (mounted) ToastUtils.showSuccess('书名修改成功', context: context);
        } catch (e, stackTrace) {
          if (!mounted) return;
          ErrorHelper.showErrorWithLog(
            context,
            '修改书名失败',
            error: e,
            stackTrace: stackTrace,
            category: LogCategory.database,
            tags: ['book_page', 'edit_title', 'failed'],
          );
        }
      },
    );
  }

  /// 设置封面（作品页 ⋯；与书架长按菜单同一实现）
  Future<void> _setCoverOnBookPage() async {
    Uint8List? bytes;
    try {
      bytes = await ImagePickerService().pickAndCrop();
    } on ImageTooLargeException catch (e) {
      if (!mounted) return;
      ToastUtils.showError('$e', context: context);
      return;
    } catch (e, stackTrace) {
      if (!mounted) return;
      ErrorHelper.showErrorWithLog(
        context,
        '选择图片失败',
        error: e,
        stackTrace: stackTrace,
        category: LogCategory.database,
        tags: ['book_page', 'cover', 'pick', 'failed'],
      );
      return;
    }
    if (bytes == null) return;
    try {
      final mediaId =
          await ref.read(mediaProxyProvider).upload(bytes, MediaKind.image);
      await ref
          .read(bookshelfMutationProvider.notifier)
          .updateCoverMediaId(widget.novel.url, mediaId);
      if (mounted) ToastUtils.showSuccess('封面已设置', context: context);
    } catch (e, stackTrace) {
      if (!mounted) return;
      ErrorHelper.showErrorWithLog(
        context,
        '设置封面失败',
        error: e,
        stackTrace: stackTrace,
        category: LogCategory.database,
        tags: ['book_page', 'cover', 'set', 'failed'],
      );
    }
  }

  /// 构建错误视图
  Widget _buildErrorView(ChapterListState state, ChapterList notifier) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            state.errorMessage,
            style: AppTypography.bodyProse.copyWith(
              fontSize: 15,
              color: context.appColors.error,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: () => notifier.refreshChapters(forceRefresh: true),
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }

  /// 构建番外模式的「返回主线」按钮
  Widget _buildBackToMainButton() {
    return IconButton(
      icon: const Icon(Icons.home_outlined),
      tooltip: '返回主线目录',
      onPressed: _goBackToMainNovel,
    );
  }

  /// 番外目录页跳回宿主小说的目录页
  Future<void> _goBackToMainNovel() async {
    final anchorUrl = widget.novel.anchorNovelUrl;
    if (anchorUrl == null) return;
    try {
      final mainNovel =
          await ref.read(novelRepositoryProvider).getNovelByUrl(anchorUrl);
      if (!mounted) return;
      if (mainNovel == null) {
        ToastUtils.show('宿主小说不存在（可能已删除）');
        return;
      }
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => BookPageScreen(novel: mainNovel),
        ),
      );
    } catch (e) {
      ToastUtils.show('返回主线失败: $e');
    }
  }

  /// 解析番外的锚点章标题（AppBar 副标题用）；宿主章已删除时保持 null
  Future<void> _resolveAnchorChapterTitle() async {
    final anchorNovelUrl = widget.novel.anchorNovelUrl;
    final anchorChapterUrl = widget.novel.anchorChapterUrl;
    if (!widget.novel.isSideStory ||
        anchorNovelUrl == null ||
        anchorChapterUrl == null) {
      return;
    }
    try {
      final chapters = await ref
          .read(chapterRepositoryProvider)
          .getCachedNovelChapters(anchorNovelUrl);
      for (final c in chapters) {
        if (c.url == anchorChapterUrl) {
          if (mounted) setState(() => _anchorChapterTitle = c.title);
          return;
        }
      }
      // 未命中 = 锚点章已被删除；保持 null（AppBar 显示「原章节已移除」）
    } catch (_) {
      // 解析失败不阻断页面，副标题回退为「原章节已移除」
    }
  }

  Widget _buildNormalChapterList(ChapterListState state) {
    final pageChapters = _getCurrentPageChapters(state);

    return ListView.builder(
      controller: _scrollController,
      itemCount: pageChapters.length,
      itemBuilder: (context, index) {
        final chapter = pageChapters[index];
        // 计算在全部章节中的实际索引
        final globalIndex =
            (state.currentPage - 1) * ChapterConstants.chaptersPerPage + index;
        final isLastRead = globalIndex == state.lastReadChapterIndex;
        final isUserChapter = chapter.isUserInserted;

        return ChapterListItem(
          chapter: chapter,
          isLastRead: isLastRead,
          isUserChapter: isUserChapter,
          isCached: chapter.isCached,
          isRead: chapter.isRead,
          sideStoryCount: _sideStoryCounts[chapter.url] ?? 0,
          markCount: _markCounts[chapter.url] ?? 0,
          onSideStoryTap: () => _openChapterSideStories(chapter),
          onTap: () => _navigateToReader(chapter, state),
          onLongPress: () => ref
              .read(chapterListProvider(widget.novel).notifier)
              .toggleReorderingMode(),
          onInsert: () => _showInsertChapterDialog(index),
          onDelete: chapter.isUserInserted
              ? () => _showDeleteChapterDialog(chapter, index)
              : null,
        );
      },
    );
  }

  /// 构建可重排的章节列表
  Widget _buildReorderableChapterList(
    ChapterListState state,
    ChapterList notifier,
  ) {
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

  /// 构建分页控制栏
  Widget _buildPaginationControl(ChapterListState state, ChapterList notifier) {
    final colors = context.appColors;
    final colorScheme = Theme.of(context).colorScheme;

    final isFirstPage = state.currentPage <= 1;
    final isLastPage = state.currentPage >= state.totalPages;

    // 次级按钮（首页 / 末页）：小图标 + 浅色
    Widget buildSecondaryButton({
      required IconData icon,
      required VoidCallback? onPressed,
      required String tooltip,
    }) {
      return IconButton(
        icon: Icon(icon, size: 20),
        onPressed: onPressed,
        tooltip: tooltip,
        constraints: const BoxConstraints(minHeight: 36, minWidth: 36),
        padding: EdgeInsets.zero,
        color: colorScheme.onSurfaceVariant,
        disabledColor: colorScheme.onSurfaceVariant.withValues(alpha: 0.3),
      );
    }

    // 主按钮（上一页 / 下一页）：圆形琥珀色背景
    Widget buildPrimaryButton({
      required IconData icon,
      required VoidCallback? onPressed,
      required String tooltip,
    }) {
      final enabled = onPressed != null;
      return Tooltip(
        message: tooltip,
        child: Material(
          color: enabled
              ? colors.agentAccent
              : colors.agentAccent.withValues(alpha: 0.3),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: SizedBox(
              height: 36,
              width: 36,
              child: Icon(
                icon,
                size: 22,
                color: colors.agentOnBrand,
              ),
            ),
          ),
        ),
      );
    }

    return Card(
      elevation: 1,
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
      ),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // 首页按钮
            buildSecondaryButton(
              icon: Icons.first_page,
              onPressed: isFirstPage ? null : () => notifier.goToPage(1),
              tooltip: '首页',
            ),
            const SizedBox(width: 4),
            // 上一页按钮（主按钮）
            buildPrimaryButton(
              icon: Icons.chevron_left,
              onPressed: isFirstPage
                  ? null
                  : () => notifier.goToPage(state.currentPage - 1),
              tooltip: '上一页',
            ),
            // 页码显示
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                '第 ${state.currentPage} / ${state.totalPages} 页',
                style: AppTypography.metaItalic.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            // 下一页按钮（主按钮）
            buildPrimaryButton(
              icon: Icons.chevron_right,
              onPressed: isLastPage
                  ? null
                  : () => notifier.goToPage(state.currentPage + 1),
              tooltip: '下一页',
            ),
            const SizedBox(width: 4),
            // 末页按钮
            buildSecondaryButton(
              icon: Icons.last_page,
              onPressed:
                  isLastPage ? null : () => notifier.goToPage(state.totalPages),
              tooltip: '末页',
            ),
          ],
        ),
      ),
    );
  }

  /// 获取当前页章节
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

  /// 切换书架状态（移出走统一级联 + 二次确认；加入走 toggleBookshelf）
  Future<void> _handleToggleBookshelf(ChapterList notifier) async {
    final state = ref.read(chapterListProvider(widget.novel));
    try {
      if (state.isInBookshelf) {
        final mutation = ref.read(bookshelfMutationProvider.notifier);
        final boundGames = await mutation.boundGames(widget.novel);
        if (!mounted) return;
        final confirmed = await ConfirmDialog.show(
          context,
          title: '移出书架',
          message: boundGames.isEmpty
              ? '把《${widget.novel.title}》移出书架吗？\n已缓存的章节会保留，'
                  '之后可重新添加。'
              : '《${widget.novel.title}》被 ${boundGames.length} 个文字游戏绑定'
                  '（共享其角色卡），移除后将一并删除这些游戏及其剧情记录，'
                  '已缓存的章节会保留。\n确定移出吗？',
          confirmText: '移出书架',
        );
        if (confirmed != true) return;
        await mutation.removeNovelCascade(widget.novel);
        if (mounted) {
          ToastUtils.showInfo('已从书架移除');
          // 同步目录 state.isInBookshelf（作品页 ⋯ 菜单文案依赖）
          await notifier.refreshBookshelfStatus();
        }
      } else {
        await notifier.toggleBookshelf();
        if (mounted) ToastUtils.show('已添加到书架');
      }
    } catch (e) {
      if (mounted) {
        ToastUtils.showError('操作失败: $e');
      }
    }
  }

  /// 显示清除缓存对话框
  ///
  /// 与项目其它确认弹窗统一走共享组件 [ConfirmDialog]；
  /// barrierDismissible: false 保持原「点外部不可关闭」语义。
  Future<void> _showClearCacheDialog(ChapterList notifier) async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: '清除缓存',
      message: '确定要清除该小说的所有缓存吗？',
      confirmText: '确定',
      cancelText: '取消',
      barrierDismissible: false,
    );

    if (confirmed == true) {
      try {
        await notifier.clearCache();
        if (mounted) {
          ToastUtils.show('缓存已清除');
        }
      } catch (e) {
        if (mounted) {
          ToastUtils.showError('清除缓存失败: $e');
        }
      }
    }
  }

  /// 导航到阅读页面
  Future<void> _navigateToReader(
      Chapter chapter, ChapterListState state) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ReaderScreen(
          novel: widget.novel,
          chapter: chapter,
          chapters: state.chapters,
        ),
      ),
    );

    // 返回时重新加载上次阅读位置并跳转
    if (mounted) {
      await ref
          .read(chapterListProvider(widget.novel).notifier)
          .reloadLastReadChapter();
      // 刷新章节缓存标记：阅读期间被缓存的章节需要更新 isCached
      // ReaderContentController 直接写入 chapter_cache 时不经过 PreloadService，
      // 因此返回时需主动从本地数据库重新读取最新状态
      await ref
          .read(chapterListProvider(widget.novel).notifier)
          .refreshCacheStatus();
      // 滚动到上次阅读位置
      _scrollToLastReadChapter();
    }
  }

  /// 打开某章的番外列表（章节徽标入口；点击章节行其余区域仍是进入阅读）
  Future<void> _openChapterSideStories(Chapter chapter) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SideStoryListScreen(
          novel: widget.novel,
          anchorChapterUrl: chapter.url,
          anchorChapterTitle: chapter.title,
        ),
      ),
    );
  }

  /// 滚动到上次阅读章节
  void _scrollToLastReadChapter() {
    final state = ref.read(chapterListProvider(widget.novel));
    if (state.lastReadChapterIndex < 0 || state.chapters.isEmpty) {
      return;
    }

    // 1. 计算目标页码
    const chaptersPerPage = ChapterConstants.chaptersPerPage;
    final targetPage = (state.lastReadChapterIndex ~/ chaptersPerPage) + 1;

    // 2. 如果目标页不是当前页，先跳转到目标页
    if (targetPage != state.currentPage) {
      ref.read(chapterListProvider(widget.novel).notifier).goToPage(targetPage);
    }

    // 3. 延迟滚动，确保页面跳转和ListView重建完成
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scrollController.hasClients) return;

        // 4. 计算目标章节在目标页中的索引
        final startIndex = (targetPage - 1) * chaptersPerPage;
        final indexInPage = state.lastReadChapterIndex - startIndex;

        // 5. 计算滚动位置
        final itemHeight = 56.0;
        final targetOffset = indexInPage * itemHeight;

        // 获取可视区域高度
        final viewportHeight = _scrollController.position.viewportDimension;
        final adjustedOffset = (targetOffset - viewportHeight * 0.25)
            .clamp(0.0, _scrollController.position.maxScrollExtent);

        // 6. 执行滚动动画
        _scrollController.animateTo(
          adjustedOffset,
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeOutCubic,
        );
      });
    });
  }

  /// 显示插入章节对话框
  Future<void> _showInsertChapterDialog(int afterIndex) async {
    final state = ref.read(chapterListProvider(widget.novel));

    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (context) => InsertChapterScreen(
          novel: widget.novel,
          afterIndex: afterIndex,
          chapters: state.chapters,
        ),
      ),
    );

    if (result == null || result.isEmpty || !mounted) return;

    final title = result['title'] as String;
    final content = result['content'] as String;
    final insertIndex = state.chapters.isEmpty ? 0 : afterIndex + 1;

    try {
      // 走 ChapterMutationNotifier 收口：单事务 shift+insert + bump signal
      // 触发章节列表软刷新
      await ref.read(chapterMutationProvider.notifier).createChapter(
            novelUrl: widget.novel.url,
            title: title,
            content: content,
            insertIndex: insertIndex,
          );

      // createChapter 已 bump signal 触发章节列表软刷新；这里主动 await 一次
      // softReload，保证随后读取的 state.chapters 已包含新章节（导航需要）
      if (mounted) {
        await ref.read(chapterListProvider(widget.novel).notifier).softReload();
      }

      if (mounted) {
        final newState = ref.read(chapterListProvider(widget.novel));

        // 查找刚插入的章节
        final insertedChapter = newState.chapters.firstWhere(
          (c) => c.title == title,
          orElse: () => newState.chapters.isNotEmpty
              ? newState.chapters[insertIndex]
              : newState.chapters.last,
        );

        // 跳转到阅读页面
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(
            builder: (context) => ReaderScreen(
              novel: widget.novel,
              chapter: insertedChapter,
              chapters: newState.chapters,
            ),
          ),
          (route) => route.isFirst,
        );
      }
    } catch (e) {
      if (mounted) {
        ToastUtils.showError('插入章节失败: $e');
      }
    }
  }

  /// 菜单「刷新章节」：从书源重新抓取章节列表。
  ///
  /// 确认交互收口在 UI 层，provider 只负责数据刷新。本地小说无书源，
  /// 直接重读数据库；书源小说的重抓走 headless WebView、耗时较长，
  /// 需先确认，取消则列表保持原样。
  Future<void> _refreshChaptersFromSource() async {
    if (widget.novel.url.startsWith('custom://')) {
      await ref
          .read(chapterListProvider(widget.novel).notifier)
          .refreshChapters(forceRefresh: true);
      return;
    }

    final confirmed = await ConfirmDialog.show(
      context,
      title: '刷新章节列表',
      message: '将从源站重新抓取最新章节列表，可能需要较长时间。\n\n确定要继续吗？',
      confirmText: '重新抓取',
      cancelText: '取消',
    );

    if (confirmed == true && mounted) {
      await ref
          .read(chapterListProvider(widget.novel).notifier)
          .refreshChapters(forceRefresh: true);
    }
  }

  /// 显示删除章节确认对话框
  ///
  /// 删除不可恢复，属危险操作：isDangerous: true 使确认按钮走
  /// colorScheme.error（与原 error 色按钮语义一致）。
  Future<void> _showDeleteChapterDialog(
    Chapter chapter,
    int index,
  ) async {
    final state = ref.read(chapterListProvider(widget.novel));

    final confirmed = await ConfirmDialog.show(
      context,
      title: '删除章节',
      message: '确定要删除章节"${chapter.title}"吗？\n\n'
          '共有 ${state.chapters.length} 个章节，删除后无法恢复。',
      confirmText: '删除',
      cancelText: '取消',
      isDangerous: true,
    );

    if (confirmed == true) {
      await _deleteChapter(chapter);
    }
  }

  /// 删除章节
  Future<void> _deleteChapter(Chapter chapter) async {
    try {
      // 显示加载提示
      if (mounted) {
        ToastUtils.show('正在删除章节...');
      }

      // 走 ChapterMutationNotifier 收口：单事务 delete+reindex + bump signal
      // 触发章节列表软刷新，无需手动 refreshChapters
      await ref
          .read(chapterMutationProvider.notifier)
          .deleteChapter(widget.novel.url, chapter.url);

      // 显示成功提示
      if (mounted) {
        ToastUtils.showSuccess('章节删除成功');
      }
    } catch (e) {
      // 显示错误提示
      if (mounted) {
        ToastUtils.showError('删除章节失败: $e');
      }
    }
  }
}
