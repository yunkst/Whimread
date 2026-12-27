import 'dart:async';

import 'package:flutter/foundation.dart';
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
import '../widgets/bookshelf/bookshelf_status_view.dart';
import '../widgets/bookshelf/bookshelf_toolbar.dart';
import '../widgets/bookshelf/continue_reading_card.dart';
import '../widgets/bookshelf/shelf_grid_card.dart';
import '../widgets/bookshelf/shelf_list_row.dart';
import '../widgets/common/common_widgets.dart';
import '../screens/book_page_screen.dart';
import '../screens/reader_screen.dart';
import '../core/providers/bookshelf_providers.dart';
import '../core/providers/bookshelf_mutation_provider.dart';
import '../core/providers/continue_reading_providers.dart';
import '../core/providers/database_providers.dart';
import '../core/providers/reading_context_providers.dart';
import '../core/providers/service_providers.dart';
import '../core/providers/webview_providers.dart';
import '../models/text_game.dart';
import '../models/site_script.dart';
import '../widgets/agent_chat/companion_panel.dart';
import '../dialogs/novel_edit_dialog.dart';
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
  String _searchText = '';
  Timer? _searchDebounce;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  ShelfFilter _filter = ShelfFilter.defaultFilter;
  ShelfSort _sort = ShelfSort.recent;
  bool _gridView = true;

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

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    final query = value.trim();
    if (query.isEmpty) {
      if (_searchText.isNotEmpty) setState(() => _searchText = '');
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 180), () {
      if (mounted && query != _searchText) {
        setState(() => _searchText = query);
      }
    });
  }

  /// 只在派生输入真正变化时计算；同一次 build 的页头、chips 与列表共享结果。
  ShelfViewData _syncViewData({
    required List<Novel> novels,
    required List<Bookshelf> shelves,
    required Map<String, int> totals,
    required Map<String, int> lastReadTimes,
  }) {
    final filter = _searchActive ? const ShelfFilter.all() : _filter;
    if (_hasDerivedView &&
        identical(novels, _derivedNovels) &&
        identical(shelves, _derivedShelves) &&
        mapEquals(totals, _derivedTotals) &&
        mapEquals(lastReadTimes, _derivedLastReadTimes) &&
        _derivedQuery == _searchText &&
        _derivedFilter == filter &&
        _derivedSort == _sort) {
      return _viewData;
    }
    _derivedNovels = novels;
    _derivedShelves = shelves;
    _derivedTotals = totals;
    _derivedLastReadTimes = lastReadTimes;
    _derivedQuery = _searchText;
    _derivedFilter = filter;
    _derivedSort = _sort;
    _hasDerivedView = true;
    final siteShelves = shelves.where((s) => s.isSiteShelf);
    return _viewData = deriveShelfView(
      novels: novels,
      filter: filter,
      sort: _sort,
      query: _searchText,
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
    List<TextGame> boundGames;
    try {
      boundGames =
          await ref.read(bookshelfMutationProvider.notifier).boundGames(novel);
    } catch (e, stackTrace) {
      if (!mounted) return;
      ErrorHelper.showErrorWithLog(
        context,
        '无法确认关联的文字游戏，未执行删除，请稍后重试',
        error: e,
        stackTrace: stackTrace,
        category: LogCategory.database,
        tags: ['bookshelf', 'remove', 'precheck', 'failed'],
      );
      return;
    }
    if (!mounted) return;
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
        // 统一走完整级联路径（取消进行中游戏会话 → 删绑定游戏 → 删番外树
        // → 移除小说行），书架页与作品页共用，避免两条路径行为不一致。
        await ref
            .read(bookshelfMutationProvider.notifier)
            .removeNovelCascade(novel);
        if (mounted) {
          ToastUtils.showSuccess('已移出书架', context: context);
        }
      } catch (e, stackTrace) {
        if (!mounted) return;
        ErrorHelper.showErrorWithLog(
          context,
          '从书架移除失败，请稍后重试',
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
    final shelvesAsync = ref.watch(bookshelfShelvesProvider);
    final shelves = shelvesAsync.valueOrNull ?? const <Bookshelf>[];

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: SafeArea(
        bottom: false,
        child: ref.watch(shelfNovelsProvider(_allShelf)).when(
              loading: () => const BookshelfLoadingView(),
              error: (error, stackTrace) => BookshelfLoadErrorView(
                error: error,
                onRetry: () {
                  ref.invalidate(shelfNovelsProvider);
                  ref.invalidate(shelfCacheStatsProvider);
                  ref.invalidate(shelfLastReadTimesProvider);
                },
              ),
              data: (allNovels) {
                final lastReadTimes =
                    ref.watch(shelfLastReadTimesProvider).valueOrNull ??
                        const <String, int>{};
                final viewData = _syncViewData(
                  novels: allNovels,
                  shelves: shelves,
                  totals: _totalsMap(),
                  lastReadTimes: lastReadTimes,
                );
                return _searchActive
                    ? _buildSearchBody(viewData)
                    : _buildBody(viewData, shelves);
              },
            ),
      ),
    );
  }

  Map<String, int> _totalsMap() {
    final stats = ref.watch(shelfCacheStatsProvider(_allShelf)).valueOrNull;
    return stats == null
        ? const <String, int>{}
        : stats.map((url, s) => MapEntry(url, s.total));
  }

  Widget _buildSearchBar() => BookshelfSearchBar(
        searching: _searchActive,
        controller: _searchController,
        focusNode: _searchFocus,
        onChanged: _onSearchChanged,
        onActivate: _activateSearch,
        onCancel: _cancelSearch,
      );

  void _activateSearch() {
    setState(() => _searchActive = true);
    _searchFocus.requestFocus();
  }

  void _cancelSearch() {
    _searchDebounce?.cancel();
    _searchController.clear();
    setState(() {
      _searchText = '';
      _searchActive = false;
    });
  }

  /// 搜索态：搜索条 + 过滤结果列表
  Widget _buildSearchBody(ShelfViewData viewData) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSearchBar(),
        Expanded(
          child: viewData.visible.isEmpty
              ? BookshelfEmptyView(
                  title: '没有找到「$_searchText」',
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
                        sourceLabel: _sourceLabel(novel),
                        onTap: () => _continueReading(novel),
                        onMenu: () => _showBookshelfMenu(novel, total),
                        onOpenBookPage: () => _openBookPage(novel),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// 常规态：页头 + 续读卡 + 筛选 chips + 双视图
  Widget _buildBody(
    ShelfViewData viewData,
    List<Bookshelf> shelves,
  ) {
    final visible = viewData.visible;
    final totals = viewData.totals;
    final bool showHero =
        _filter.kind == ShelfFilterKind.all && _searchText.isEmpty;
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
          SliverToBoxAdapter(
            child: BookshelfHeader(
              viewData: viewData,
              gridView: _gridView,
              onOpenCompanion: () => showCompanionPanel(context),
              onGridViewChanged: (grid) => setState(() => _gridView = grid),
              onActivateSearch: _activateSearch,
              onRefreshShelf: () => _showRefreshSheet(context),
            ),
          ),
          // 搜索条（常驻入口：点搜索钮激活）
          SliverToBoxAdapter(child: _buildSearchBar()),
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
            child: BookshelfFilterChips(
              viewData: viewData,
              filter: _filter,
              sort: _sort,
              siteShelves: siteShelves,
              onFilterChanged: (filter) => setState(() => _filter = filter),
              onSortChanged: (sort) => setState(() => _sort = sort),
            ),
          ),
          // 书列
          if (visible.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: BookshelfEmptyView(
                title: _searchText.isEmpty ? '该筛选下暂无书目' : '没有找到「$_searchText」',
                subtitle: '换个筛选，或去站点找找。',
              ),
            )
          else if (_gridView)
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
                    return RepaintBoundary(
                      child: ShelfListRow(
                        key: ValueKey(novel.url),
                        novel: novel,
                        totalChapters: totals[novel.url] ?? 0,
                        sourceLabel: _sourceLabel(novel),
                        onTap: () => _continueReading(novel),
                        onMenu: () =>
                            _showBookshelfMenu(novel, totals[novel.url] ?? 0),
                        onOpenBookPage: () => _openBookPage(novel),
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

  /// 三列网格卡总高：封面 3:4 + 两行书名 + 作者 + 间距 + 进度条，
  /// 随列宽与 textScaler 自适应（防窄屏/大字体溢出）。
  double _shelfGridCardExtent(BuildContext context) {
    final double screenW = MediaQuery.sizeOf(context).width;
    const double horizontalPadding = 40.0;
    const double crossSpacing = 14.0;
    final double cardW = ((screenW - horizontalPadding - crossSpacing * 2) / 3)
        .clamp(60.0, 200.0);
    final double scale = MediaQuery.textScalerOf(context).scale(1.0);
    final double titleH = 13.5 * 1.3 * 2 * scale;
    final double authorH = 11.5 * 1.25 * scale;
    return (cardW * 4 / 3 + 6 + titleH + 2 + authorH + 6 + 2 + 6)
        .ceilToDouble();
  }

  String _sourceLabel(Novel novel) =>
      novel.url.startsWith('custom://') ? '原创' : _hostOf(novel.url);

  String _hostOf(String url) {
    final uri = Uri.tryParse(url);
    return (uri == null || uri.host.isEmpty) ? '站点' : uri.host;
  }

  /// 去掉章节标题的「第 N 章　」前缀（续读卡眉行；兼容中文数字章节）
  static String _stripChapterPrefix(String title) {
    return title
        .replaceFirst(RegExp(r'^第\s*[0-9一二三四五六七八九十百千零两]+\s*[章回节]\s*'), '')
        .trim();
  }
}
