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
import '../controllers/bookshelf_view_cache.dart';
import '../widgets/bookshelf/bookshelf_content.dart';
import '../widgets/bookshelf/bookshelf_long_press_menu.dart';
import '../widgets/bookshelf/bookshelf_status_view.dart';
import '../widgets/bookshelf/bookshelf_toolbar.dart';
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
  final BookshelfViewCache _viewCache = BookshelfViewCache();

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
    return _viewCache.sync(
      novels: novels,
      shelves: shelves,
      totals: totals,
      lastReadTimes: lastReadTimes,
      filter: _searchActive ? const ShelfFilter.all() : _filter,
      sort: _sort,
      query: _searchText,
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

    if (confirmed == true && mounted) {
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
          // 写路径经 BookshelfMutationNotifier，自动刷新书架查询 family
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
    if (!mounted) return;

    try {
      final mediaId =
          await ref.read(mediaProxyProvider).upload(bytes, MediaKind.image);
      if (!mounted) return;
      // 写路径经 BookshelfMutationNotifier，自动刷新书架查询 family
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
      // 写路径经 BookshelfMutationNotifier，自动刷新书架查询 family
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
      if (!mounted) return;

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
                if (_searchActive) {
                  return BookshelfSearchResults(
                    viewData: viewData,
                    searchText: _searchText,
                    searchBar: _buildSearchBar(),
                    sourceLabel: bookshelfSourceLabel,
                    onTapNovel: (novel) => _continueReading(novel),
                    onMenu: _showBookshelfMenu,
                    onOpenBookPage: (novel) => _openBookPage(novel),
                  );
                }
                return BookshelfShelfBody(
                  viewData: viewData,
                  shelves: shelves,
                  gridView: _gridView,
                  filter: _filter,
                  sort: _sort,
                  searchText: _searchText,
                  searchBar: _buildSearchBar(),
                  onRefresh: _refreshShelf,
                  onOpenCompanion: () => showCompanionPanel(context),
                  onGridViewChanged: (grid) => setState(() => _gridView = grid),
                  onActivateSearch: _activateSearch,
                  onRefreshShelf: () => _showRefreshSheet(context),
                  onFilterChanged: (filter) => setState(() => _filter = filter),
                  onSortChanged: (sort) => setState(() => _sort = sort),
                  onContinue: (novel) => _continueReading(novel),
                  onMenu: _showBookshelfMenu,
                  onOpenBookPage: (novel) => _openBookPage(novel),
                );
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

  Future<void> _refreshShelf() async {
    ref.invalidate(shelfNovelsProvider);
    ref.invalidate(shelfCacheStatsProvider);
    ref.invalidate(onlineNovelsProvider);
    ref.invalidate(shelfLastReadTimesProvider);
    ref.invalidate(continueReadingInfoProvider);
  }
}
