import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../utils/toast_utils.dart';
import '../models/novel.dart';
import '../models/bookshelf.dart';
import '../services/logger_service.dart';
import '../services/image_picker_service.dart';
import '../services/media/media_proxy.dart';
import '../services/media/media_types.dart';
import '../utils/error_helper.dart';
import '../utils/shelf_filter.dart';
import '../widgets/bookshelf/bookshelf_long_press_menu.dart';
import '../widgets/bookshelf/continue_reading_card.dart';
import '../widgets/bookshelf/shelf_grid_card.dart';
import '../widgets/bookshelf/shelf_list_row.dart';
import '../widgets/common/common_widgets.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../screens/book_page_screen.dart';
import '../screens/reader_screen.dart';
import '../core/providers/bookshelf_providers.dart';
import '../core/providers/bookshelf_mutation_provider.dart';
import '../core/providers/continue_reading_providers.dart';
import '../core/providers/database_providers.dart';
import '../core/providers/reading_context_providers.dart';
import '../core/providers/scenario_sessions_provider.dart';
import '../core/providers/side_story_mutation_provider.dart';
import '../core/providers/service_providers.dart';
import '../core/providers/text_game_providers.dart';
import '../core/providers/webview_providers.dart';
import '../models/text_game.dart';
import '../widgets/agent_chat/companion_panel.dart';
import '../services/novel_agent/agent_scenario.dart' show ScenarioIds;
import '../dialogs/novel_edit_dialog.dart';
import '../models/site_script.dart';
import '../widgets/site_bookshelf_refresh_sheet.dart';

/// 「全部」书架（无 const 构造时保证 family key 实例稳定）
const Bookshelf _allShelf = Bookshelf(kind: BookshelfKind.all, name: '全部');

class BookshelfScreen extends ConsumerStatefulWidget {
  const BookshelfScreen({super.key});

  @override
  ConsumerState<BookshelfScreen> createState() => _BookshelfScreenState();
}

class _BookshelfScreenState extends ConsumerState<BookshelfScreen> {
  bool _searchActive = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  ShelfFilter _filter = ShelfFilter.defaultFilter;
  ShelfSort _sort = ShelfSort.recent;
  bool _gridView = true;

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// 弹出「刷新网站书架」域名选择 sheet
  ///
  /// 仅传入有 bookshelf_js 缓存脚本的域名（按钮可见性已保证非空，但保险起见
  /// 再过滤一次；空列表直接 return 不弹空 sheet）。
  void _showRefreshSheet(BuildContext context) {
    final scripts =
        ref.read(siteScriptListProvider).valueOrNull ?? const <SiteScript>[];
    final candidates =
        scripts.where((s) => s.hasBookshelfJs).toList(growable: false);
    if (candidates.isEmpty) return;
    showSiteBookshelfRefreshSheet(context, candidates);
  }

  Future<void> _removeFromBookshelf(Novel novel) async {
    // 文字游戏绑定检查：游戏共享该小说的角色卡，小说移除前先一并删游戏
    var boundGames = <TextGame>[];
    try {
      final all = await ref.read(textGameRepositoryProvider).listAll();
      boundGames = all
          .where((g) => g.sourceNovelId != null && g.sourceNovelId == novel.id)
          .toList();
    } catch (_) {
      // 列表读取失败不阻断删除主流程（届时游戏成为残局，可手动删除）
    }
    final confirmed = await ConfirmDialog.show(
      context,
      title: '移出书架',
      message: boundGames.isEmpty
          ? '把《${novel.title}》移出书架吗？\n已缓存的章节会保留，'
              '之后可重新添加。'
          : '《${novel.title}》被 ${boundGames.length} 个文字游戏绑定'
              '（共享其角色卡），移除后将一并删除这些游戏及其剧情记录，'
              '已缓存的章节会保留。\n确定移出吗？',
      confirmText: '移出书架',
    );

    if (confirmed == true) {
      try {
        // 先删绑定的游戏（级联删剧情会话），再移除小说
        if (boundGames.isNotEmpty) {
          // 若其中有正在推进剧情的局，先中断该回合
          final session = ref
              .read(scenarioSessionsProvider.notifier)
              .getIfExists(ScenarioIds.textGame);
          if (session != null &&
              boundGames.any((g) => g.chatSessionId == session.sessionId)) {
            await session.cancel();
          }
          final gameRepo = ref.read(textGameRepositoryProvider);
          for (final g in boundGames) {
            await gameRepo.delete(g.id!);
          }
          ref.invalidate(textGamesProvider);
        }
        // 级联删除该书挂载的全部番外（含番外的番外）——番外入口随宿主小说
        // 消失，保留只会成为孤儿数据。宿主自身的章节/缓存不受影响。
        await ref
            .read(sideStoryMutationProvider.notifier)
            .deleteSideStoriesOfNovel(novel.url);
        // 从数据库中删除小说（这会删除bookshelf表中的记录）
        // 写路径经 BookshelfMutationNotifier，自动 invalidate bookshelfNovelsProvider
        await ref
            .read(bookshelfMutationProvider.notifier)
            .removeNovel(novel.url);
        if (mounted) {
          ToastUtils.showSuccess('已移出书架', context: context);
        }
      } catch (e, stackTrace) {
        if (!mounted) return;
        ErrorHelper.showErrorWithLog(
          context,
          '从书架移除失败',
          error: e,
          stackTrace: stackTrace,
          category: LogCategory.database,
          tags: ['bookshelf', 'remove', 'failed'],
        );
      }
    }
  }

  /// 编辑小说书名
  Future<void> _editNovelTitle(Novel novel) async {
    await NovelEditDialog.show(
      context: context,
      originalTitle: novel.title,
      onConfirm: (newTitle) async {
        try {
          // 写路径经 BookshelfMutationNotifier，自动 invalidate bookshelfNovelsProvider
          await ref
              .read(bookshelfMutationProvider.notifier)
              .updateTitle(novel.url, newTitle);
          if (mounted) {
            ToastUtils.showSuccess('书名修改成功', context: context);
          }
        } catch (e, stackTrace) {
          if (!mounted) return;
          ErrorHelper.showErrorWithLog(
            context,
            '修改书名失败',
            error: e,
            stackTrace: stackTrace,
            category: LogCategory.database,
            tags: ['bookshelf', 'edit_title', 'failed'],
          );
        }
      },
    );
  }

  /// 从相册选图、裁剪并设为小说封面。
  ///
  /// 复用 [ImagePickerService]（相册选图 + 自由裁剪）+ [MediaProxy.upload]
  /// 生成 `local_` mediaId，写入 bookshelf.coverMediaId，并刷新书架列表。
  /// 用户在选图/裁剪任一步取消则静默返回；图片 >10MB 提示。
  ///
  /// 注意：用 url 定位（书架页 Novel 不含 id，避免 novelId==null 静默失败）。
  Future<void> _setNovelCover(Novel novel) async {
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
        tags: ['bookshelf', 'cover', 'pick', 'failed'],
      );
      return;
    }
    if (bytes == null) return; // 用户取消

    try {
      final mediaId =
          await ref.read(mediaProxyProvider).upload(bytes, MediaKind.image);
      // 写路径经 BookshelfMutationNotifier，自动 invalidate bookshelfNovelsProvider
      await ref
          .read(bookshelfMutationProvider.notifier)
          .updateCoverMediaId(novel.url, mediaId);
      if (mounted) {
        ToastUtils.showSuccess('封面已设置', context: context);
      }
      LoggerService.instance.i(
        '设置封面: novelUrl=${novel.url} mediaId=$mediaId',
        category: LogCategory.database,
        tags: ['bookshelf', 'cover', 'set'],
      );
    } catch (e, stackTrace) {
      if (!mounted) return;
      ErrorHelper.showErrorWithLog(
        context,
        '设置封面失败',
        error: e,
        stackTrace: stackTrace,
        category: LogCategory.database,
        tags: ['bookshelf', 'cover', 'set', 'failed'],
      );
    }
  }

  /// 删除小说封面（仅清空 coverMediaId，不删除 media 文件）。
  ///
  /// 与 set_novel_cover 工具的 mediaId=null 语义一致——media 是共享资源，
  /// 同一张图也可能被章节插图/角色头像引用，故不在此级联删除文件。
  ///
  /// 用 url 定位（书架页 Novel 不含 id，避免 novelId==null 静默失败）。
  Future<void> _removeNovelCover(Novel novel) async {
    try {
      // 写路径经 BookshelfMutationNotifier，自动 invalidate bookshelfNovelsProvider
      await ref
          .read(bookshelfMutationProvider.notifier)
          .removeCoverMediaId(novel.url);
      if (mounted) {
        ToastUtils.showSuccess('封面已删除', context: context);
      }
      LoggerService.instance.i(
        '删除封面: novelUrl=${novel.url}',
        category: LogCategory.database,
        tags: ['bookshelf', 'cover', 'remove'],
      );
    } catch (e, stackTrace) {
      if (!mounted) return;
      ErrorHelper.showErrorWithLog(
        context,
        '删除封面失败',
        error: e,
        stackTrace: stackTrace,
        category: LogCategory.database,
        tags: ['bookshelf', 'cover', 'remove'],
      );
    }
  }

  /// 点书即读：直接打开上次阅读的章节（无记录 → 第一章）
  Future<void> _continueReading(Novel novel) async {
    try {
      final novelRepository = ref.read(novelRepositoryProvider);
      final lastChapterIndex =
          await novelRepository.getLastReadChapter(novel.url);

      // 使用 ChapterLoader 加载章节列表
      final chapterLoader = ref.read(chapterLoaderProvider);
      final chapters = await chapterLoader.loadChapters(novel.url);

      if (chapters.isEmpty) {
        if (mounted) {
          ToastUtils.showWarning('章节列表为空', context: context);
        }
        return;
      }

      // 无阅读记录 → 从第一章开始（点书即读语义）
      int index = lastChapterIndex;
      if (index < 0) index = 0;

      if (index >= chapters.length) {
        if (mounted) {
          ToastUtils.showWarning(
            '上次阅读的章节不存在，已跳转到第一章',
            context: context,
          );
        }
        index = 0;
      }

      final targetChapter = chapters[index];
      if (mounted) {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => ReaderScreen(
              novel: novel,
              chapter: targetChapter,
              chapters: chapters,
            ),
          ),
        );
      }
    } catch (e, stackTrace) {
      if (!mounted) return;
      ErrorHelper.showErrorWithLog(
        context,
        '打开章节失败',
        error: e,
        stackTrace: stackTrace,
        category: LogCategory.ui,
        tags: ['bookshelf', 'continue_reading', 'failed'],
      );
    }
  }

  /// 长按菜单（居中弹层，按频率分组）
  void _showBookshelfMenu(Novel novel, int totalChapters) {
    showBookshelfMenu(
      context: context,
      novel: novel,
      percent: readPercent(novel, totalChapters),
      onContinue: () => _continueReading(novel),
      onOpenBookPage: () => _openBookPage(novel),
      onCompanion: () {
        // 伴读这本书：写入该书的阅读上下文再拉起伴读对话
        ref.read(readingContextProvider.notifier).state = ReadingContext(
          novelTitle: novel.title,
          novelUrl: novel.url,
        );
        showCompanionPanel(context);
      },
      onEditTitle: () => _editNovelTitle(novel),
      onSetCover: () async => _setNovelCover(novel),
      onRemoveCover: () => _removeNovelCover(novel),
      onRemove: () => _removeFromBookshelf(novel),
    );
  }

  /// 作品页（书籍详情 · 目录 · 人物）
  void _openBookPage(Novel novel) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => BookPageScreen(novel: novel),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;
    final allNovels = ref.watch(shelfNovelsProvider(_allShelf)).valueOrNull ??
        const <Novel>[];
    final lastReadTimes = ref.watch(shelfLastReadTimesProvider).valueOrNull ??
        const <String, int>{};
    final totals = _totalsMap();
    final shelves =
        ref.watch(bookshelfShelvesProvider).valueOrNull ?? const <Bookshelf>[];

    // 统计副标：N 本 · 在读 n · 原创 n
    final int readingCount = allNovels
        .where((n) => matchesShelfFilter(
            n, const ShelfFilter.reading(), totals[n.url] ?? 0))
        .length;
    final int originalCount =
        allNovels.where((n) => n.url.startsWith('custom://')).length;

    final String query = _searchController.text;
    final bool searching = _searchActive;
    final List<Novel> visible = applyShelfView(
      novels: allNovels,
      filter: searching ? const ShelfFilter.all() : _filter,
      sort: _sort,
      query: query,
      lastReadTimes: lastReadTimes,
      totals: totals,
    );

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: SafeArea(
        bottom: false,
        child: searching
            ? _buildSearchBody(visible, query)
            : _buildBody(allNovels, visible, shelves, totals, lastReadTimes,
                readingCount, originalCount, c, theme),
      ),
    );
  }

  Map<String, int> _totalsMap() {
    final stats = ref.watch(shelfCacheStatsProvider(_allShelf)).valueOrNull;
    return stats == null
        ? const <String, int>{}
        : stats.map((url, s) => MapEntry(url, s.total));
  }

  /// 搜索态：搜索条 + 过滤结果列表
  Widget _buildSearchBody(List<Novel> visible, String query) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSearchBar(theme),
        Expanded(
          child: visible.isEmpty
              ? _emptyView(
                  title: '没有找到「${query.trim()}」',
                  subtitle: '换个关键词，或去找书看看。',
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final novel = visible[index];
                    return ShelfListRow(
                      novel: novel,
                      totalChapters: _totalsMap()[novel.url] ?? 0,
                      sourceLabel: _sourceLabel(novel),
                      onTap: () => _continueReading(novel),
                      onMenu: () => _showBookshelfMenu(
                          novel, _totalsMap()[novel.url] ?? 0),
                      onOpenBookPage: () => _openBookPage(novel),
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// 常规态：页头 + 续读卡 + 筛选 chips + 双视图
  Widget _buildBody(
    List<Novel> allNovels,
    List<Novel> visible,
    List<Bookshelf> shelves,
    Map<String, int> totals,
    Map<String, int> lastReadTimes,
    int readingCount,
    int originalCount,
    AppColors c,
    ThemeData theme,
  ) {
    final bool showHero = _filter.kind == ShelfFilterKind.all &&
        _searchController.text.trim().isEmpty;
    final siteShelves = shelves.where((s) => s.isSiteShelf).toList();

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(shelfNovelsProvider);
        ref.invalidate(shelfCacheStatsProvider);
        ref.invalidate(onlineNovelsProvider);
        ref.invalidate(shelfLastReadTimesProvider);
        ref.invalidate(continueReadingInfoProvider);
      },
      child: CustomScrollView(
        slivers: [
          // 页头
          SliverToBoxAdapter(child: _buildHeader(c, theme)),
          // 搜索条（常驻入口：点搜索钮激活）
          SliverToBoxAdapter(child: _buildSearchBar(theme)),
          // 续读卡（仅全部筛选 + 无搜索词）
          if (showHero)
            SliverToBoxAdapter(
              child: ref.watch(continueReadingInfoProvider).when(
                    loading: () => const SizedBox(height: 120),
                    error: (_, __) => const SizedBox.shrink(),
                    data: (info) => info == null
                        ? const SizedBox(height: 8)
                        : ContinueReadingCard(
                            data: ContinueReadingCardData(
                              novel: info.novel,
                              chapterIndex: info.chapterIndex,
                              chapterName:
                                  _stripChapterPrefix(info.chapter.title),
                              lastLine: info.lastLine,
                              percent: info.percent,
                              totalChapters: info.totalChapters,
                            ),
                            onRead: () => _continueReading(info.novel),
                            onOpenBookPage: () => _openBookPage(info.novel),
                          ),
                  ),
            ),
          // 筛选 chips + 排序
          SliverToBoxAdapter(
            child: _buildChips(allNovels, totals, siteShelves, c, theme),
          ),
          // 书列
          if (visible.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _emptyView(
                title: _searchController.text.trim().isEmpty
                    ? '该筛选下暂无书目'
                    : '没有找到「${_searchController.text.trim()}」',
                subtitle: '换个筛选，或去站点找找。',
              ),
            )
          else if (_gridView)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 60),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 20,
                  crossAxisSpacing: 14,
                  childAspectRatio: 0.52,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final novel = visible[index];
                    return ShelfGridCard(
                      novel: novel,
                      totalChapters: totals[novel.url] ?? 0,
                      onTap: () => _continueReading(novel),
                      onMenu: () =>
                          _showBookshelfMenu(novel, totals[novel.url] ?? 0),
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
                    return ShelfListRow(
                      novel: novel,
                      totalChapters: totals[novel.url] ?? 0,
                      sourceLabel: _sourceLabel(novel),
                      onTap: () => _continueReading(novel),
                      onMenu: () =>
                          _showBookshelfMenu(novel, totals[novel.url] ?? 0),
                      onOpenBookPage: () => _openBookPage(novel),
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

  /// 页头：标题 + 统计 + 视图切换/搜索/云同步
  Widget _buildHeader(AppColors c, ThemeData theme) {
    final allNovels = ref.watch(shelfNovelsProvider(_allShelf)).valueOrNull ??
        const <Novel>[];
    final readingCount = allNovels
        .where((n) => matchesShelfFilter(
            n, const ShelfFilter.reading(), _totalsMap()[n.url] ?? 0))
        .length;
    final originalCount =
        allNovels.where((n) => n.url.startsWith('custom://')).length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 16, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '书架',
                  style: AppTypography.display.copyWith(color: c.ink),
                ),
                const SizedBox(height: 4),
                Text(
                  '${allNovels.length} 本 · 在读 $readingCount · 原创 $originalCount',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(fontSize: 12.5, color: c.inkSoft),
                ),
              ],
            ),
          ),
          // 伴读固定入口（P4：取代全局悬浮球）
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: TextButton.icon(
              onPressed: () => showCompanionPanel(context),
              icon: Icon(Icons.auto_awesome, size: 15, color: c.agentAccent),
              label: Text('伴读',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: c.agentAccent)),
              style: TextButton.styleFrom(
                backgroundColor: c.accent2.withValues(alpha: 0.10),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: const StadiumBorder(),
              ),
            ),
          ),
          // 双视图切换
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: c.line),
            ),
            padding: const EdgeInsets.all(3),
            child: Row(
              children: [
                _viewToggle(
                  icon: Icons.grid_view_rounded,
                  selected: _gridView,
                  c: c,
                  onTap: () => setState(() => _gridView = true),
                ),
                _viewToggle(
                  icon: Icons.view_list_rounded,
                  selected: !_gridView,
                  c: c,
                  onTap: () => setState(() => _gridView = false),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            icon: Icon(Icons.search, size: 22, color: c.ink),
            tooltip: '搜索',
            onPressed: () {
              setState(() => _searchActive = true);
              _searchFocus.requestFocus();
            },
          ),
          // 刷新网站书架：仅当任一域名有 bookshelf_js 缓存脚本时显示
          Consumer(
            builder: (context, ref, _) {
              final scripts =
                  ref.watch(siteScriptListProvider).valueOrNull ?? const [];
              final hasBookshelfScript =
                  scripts.any((SiteScript s) => s.hasBookshelfJs);
              if (!hasBookshelfScript) return const SizedBox.shrink();
              return IconButton(
                icon: Icon(Icons.cloud_sync_outlined, size: 22, color: c.ink),
                tooltip: '刷新网站书架',
                onPressed: () => _showRefreshSheet(context),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _viewToggle({
    required IconData icon,
    required bool selected,
    required AppColors c,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 34,
        height: 26,
        decoration: BoxDecoration(
          color: selected ? c.ink : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        alignment: Alignment.center,
        child: Icon(
          icon,
          size: 16,
          color: selected ? c.surface : c.inkSoft,
        ),
      ),
    );
  }

  /// 搜索条（搜索态显示输入框 + 取消；非搜索态显示为可点条）
  Widget _buildSearchBar(ThemeData theme) {
    final c = context.appColors;
    final bool searching = _searchActive;
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 4),
      child: Row(
        children: [
          Expanded(
            child: searching
                ? TextField(
                    controller: _searchController,
                    focusNode: _searchFocus,
                    style: TextStyle(fontSize: 14, color: c.ink),
                    decoration: InputDecoration(
                      hintText: '搜索书名或作者',
                      hintStyle: TextStyle(fontSize: 14, color: c.inkSoft),
                      prefixIcon:
                          Icon(Icons.search, size: 18, color: c.inkSoft),
                      contentPadding: EdgeInsets.zero,
                      filled: true,
                      fillColor: c.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: c.line),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: c.line),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: c.line2),
                      ),
                      isDense: true,
                    ),
                    onChanged: (_) => setState(() {}),
                  )
                : InkWell(
                    onTap: () {
                      setState(() => _searchActive = true);
                      _searchFocus.requestFocus();
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      height: 40,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: c.line),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.search, size: 18, color: c.inkSoft),
                          const SizedBox(width: 8),
                          Text('搜索书名或作者',
                              style: TextStyle(fontSize: 14, color: c.inkSoft)),
                        ],
                      ),
                    ),
                  ),
          ),
          if (searching) ...[
            const SizedBox(width: 10),
            InkWell(
              onTap: () {
                _searchController.clear();
                setState(() => _searchActive = false);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text('取消',
                    style: TextStyle(fontSize: 15, color: c.agentAccent)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 筛选 chips + 行尾排序 chip
  Widget _buildChips(
    List<Novel> allNovels,
    Map<String, int> totals,
    List<Bookshelf> siteShelves,
    AppColors c,
    ThemeData theme,
  ) {
    Widget chip(
      String label,
      int count,
      bool selected,
      VoidCallback onTap, {
      IconData? icon,
    }) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            color: selected ? c.ink : c.surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? c.ink : c.line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14, color: selected ? c.surface : c.inkSoft),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: selected ? c.surface : c.ink,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 11,
                  color:
                      selected ? c.surface.withValues(alpha: 0.75) : c.inkSoft,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      );
    }

    int countFor(ShelfFilter filter) => allNovels
        .where((n) => matchesShelfFilter(n, filter, totals[n.url] ?? 0))
        .length;

    final List<Widget> chips = [
      chip('全部', allNovels.length, _filter.kind == ShelfFilterKind.all, () {
        setState(() => _filter = const ShelfFilter.all());
      }),
      chip('原创', countFor(const ShelfFilter.original()),
          _filter.kind == ShelfFilterKind.original, () {
        setState(() => _filter = const ShelfFilter.original());
      }),
      chip('在读', countFor(const ShelfFilter.reading()),
          _filter.kind == ShelfFilterKind.reading, () {
        setState(() => _filter = const ShelfFilter.reading());
      }),
      chip('读完', countFor(const ShelfFilter.finished()),
          _filter.kind == ShelfFilterKind.finished, () {
        setState(() => _filter = const ShelfFilter.finished());
      }),
      // 动态站点 chips（保留多站点分架能力）
      for (final shelf in siteShelves)
        chip(
          shelf.name,
          countFor(ShelfFilter.site(shelf.domain)),
          _filter.kind == ShelfFilterKind.site &&
              _filter.siteHost == shelf.domain,
          () => setState(() => _filter = ShelfFilter.site(shelf.domain!)),
        ),
    ];

    // 排序 chip（行尾）
    final Widget sortChip = chip(
      _sort == ShelfSort.recent ? '最近阅读' : '书名',
      visibleCountForSort(allNovels, totals),
      false,
      () => setState(() => _sort =
          _sort == ShelfSort.recent ? ShelfSort.title : ShelfSort.recent),
      icon: Icons.swap_vert_rounded,
    );

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(22, 14, 16, 12),
      child: Row(
        children: [
          // 注意：此处行在横向 SingleChildScrollView 里，宽度无界——
          // 不能放 Spacer/Expanded（flex 在无界约束下无法求解，布局必炸；
          // 曾与「Spacer 被 Padding 包住→FlexParentData 崩」叠加导致
          // release 启动 ANR，P3 实证）。排序 chip 直接跟随即可。
          for (final chipWidget in chips)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: chipWidget,
            ),
          sortChip,
        ],
      ),
    );
  }

  int visibleCountForSort(List<Novel> novels, Map<String, int> totals) {
    return novels.length;
  }

  String _sourceLabel(Novel novel) =>
      novel.url.startsWith('custom://') ? '原创' : _hostOf(novel.url);

  String _hostOf(String url) {
    final uri = Uri.tryParse(url);
    return (uri == null || uri.host.isEmpty) ? '站点' : uri.host;
  }

  /// 空态（图标 + 标题 + 说明）
  Widget _emptyView({required String title, required String subtitle}) {
    final c = context.appColors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(26),
              border: Border.all(color: c.line),
            ),
            alignment: Alignment.center,
            child:
                Icon(Icons.menu_book_outlined, size: 38, color: c.agentAccent),
          ),
          const SizedBox(height: 14),
          Text(title, style: AppTypography.head.copyWith(color: c.ink)),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: TextStyle(fontSize: 12.5, color: c.inkSoft),
          ),
        ],
      ),
    );
  }

  /// 去掉章节标题的「第 N 章　」前缀（续读卡眉行）
  static String _stripChapterPrefix(String title) {
    return title.replaceFirst(RegExp(r'^第\s*\d+\s*[章回节]\s*'), '').trim();
  }
}
