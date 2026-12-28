/// ChapterListScreen Providers
///
/// 管理 ChapterListScreen 的所有状态和逻辑
/// 使用 Riverpod 的 StateNotifier 和 FutureProvider 进行状态管理
library;

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:riverpod/riverpod.dart';
import '../../models/novel.dart';
import '../../models/chapter.dart';
import '../../services/preload_progress_update.dart';
import '../../services/logger_service.dart';
import '../../services/headless_webview_errors.dart';
import '../../utils/toast_utils.dart';
import '../../constants/chapter_constants.dart';
import 'chapter_mutation_provider.dart';
import 'chapter_mutation_signal_provider.dart';
import 'service_providers.dart';
import 'database_providers.dart';
import 'bookshelf_mutation_provider.dart';

part 'chapter_list_providers.g.dart';

/// 从异常提取用户可读消息。
///
/// Headless WebView 相关异常（[NoExtractionScriptException]/
/// [WebViewBusyException]/[PageLoadFailedException]）携带 `userMessage`，
/// 直接展示原始 `toString()` 会暴露内部表示，故统一走此 helper。
String _exceptionUserMessage(Object e) {
  if (e is NoExtractionScriptException) return e.userMessage;
  if (e is WebViewBusyException) return e.userMessage;
  if (e is PageLoadFailedException) return e.userMessage;
  return '加载章节列表失败: $e';
}

/// ChapterListScreen 状态类
class ChapterListState {
  final List<Chapter> chapters;
  final bool isLoading;
  final bool isInBookshelf;
  final String errorMessage;
  final int lastReadChapterIndex;
  final int currentPage;
  final int totalPages;
  final bool isReorderingMode;

  const ChapterListState({
    this.chapters = const [],
    this.isLoading = true,
    this.isInBookshelf = false,
    this.errorMessage = '',
    this.lastReadChapterIndex = -1,
    this.currentPage = 1,
    this.totalPages = 1,
    this.isReorderingMode = false,
  });

  /// 获取已缓存章节数量
  ///
  /// 直接从 chapters 列表统计，数据源来自 getCachedNovelChapters 的 LEFT JOIN。
  int get cachedCount => chapters.where((c) => c.isCached).length;

  ChapterListState copyWith({
    List<Chapter>? chapters,
    bool? isLoading,
    bool? isInBookshelf,
    String? errorMessage,
    int? lastReadChapterIndex,
    int? currentPage,
    int? totalPages,
    bool? isReorderingMode,
  }) {
    return ChapterListState(
      chapters: chapters ?? this.chapters,
      isLoading: isLoading ?? this.isLoading,
      isInBookshelf: isInBookshelf ?? this.isInBookshelf,
      errorMessage: errorMessage ?? this.errorMessage,
      lastReadChapterIndex: lastReadChapterIndex ?? this.lastReadChapterIndex,
      currentPage: currentPage ?? this.currentPage,
      totalPages: totalPages ?? this.totalPages,
      isReorderingMode: isReorderingMode ?? this.isReorderingMode,
    );
  }
}

/// 章节列表状态与异步请求逻辑，供旧 Novel family 和稳定 URL family 复用。
// ignore: invalid_use_of_internal_member
mixin ChapterListLogic on BuildlessAutoDisposeNotifier<ChapterListState> {
  Novel get novel;

  int _epoch = 0;
  int _chapterRequestSequence = 0;
  bool _disposed = false;

  ChapterListState initialize(Novel novel) {
    final epoch = ++_epoch;
    _disposed = false;
    ref.onDispose(() {
      if (epoch == _epoch) _disposed = true;
    });
    // 监听章节变更信号（ChapterMutationNotifier 写库后 bump）：触发软刷新，
    // 只重读 chapters 替换 state，保留分页/loading/重排状态。
    //
    // 必须在 build 同步阶段注册（与下方 microtask 同级），不能放在异步回调里——
    // 否则第一次 bump 若发生在 listen 注册前会丢失。
    ref.listen(chapterMutationSignalProvider(novel.url), (_, __) {
      softReload();
    });

    // 使用 Future.microtask 确保 build() 返回后再执行异步操作
    // 避免 "Tried to read the state of an uninitialized provider" 错误
    Future.microtask(() {
      if (_isCurrent(epoch)) _initializeData(epoch);
    });
    return const ChapterListState();
  }

  bool _isCurrent(int epoch) => !_disposed && epoch == _epoch;

  bool _isCurrentChapterRequest(int epoch, int request) =>
      _isCurrent(epoch) && request == _chapterRequestSequence;

  /// 初始化数据
  Future<void> _initializeData(int epoch) async {
    LoggerService.instance.d(
      '开始初始化章节数据: novel=${novel.title}',
      category: LogCategory.ui,
      tags: ['provider', 'chapter-list', 'init'],
    );
    try {
      // 并行执行所有独立的初始化操作
      await Future.wait([
        _loadChapters(epochOverride: epoch),
        _checkBookshelfStatus(epoch),
        _loadLastReadChapter(epoch),
      ]);

      if (_isCurrent(epoch)) {
        LoggerService.instance.i(
          '所有异步数据初始化完成',
          category: LogCategory.ui,
          tags: ['chapter-list'],
        );
      }
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '初始化数据失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.ui,
        tags: ['provider', 'chapter-list', 'init'],
      );
      if (!_isCurrent(epoch)) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: _exceptionUserMessage(e),
      );
    }
  }

  /// 加载章节列表：优先本地缓存；forceRefresh 或缓存为空时从书源刷新。
  Future<void> _loadChapters({
    bool forceRefresh = false,
    int? epochOverride,
  }) async {
    final epoch = epochOverride ?? _epoch;
    final request = ++_chapterRequestSequence;
    final chapterLoader = ref.read(chapterLoaderProvider);

    if (!_isCurrentChapterRequest(epoch, request)) return;
    state = state.copyWith(isLoading: true, errorMessage: '');

    try {
      // 先尝试从缓存加载
      final cachedChapters = await chapterLoader.loadChapters(novel.url);
      if (!_isCurrentChapterRequest(epoch, request)) return;

      if (cachedChapters.isNotEmpty && !forceRefresh) {
        // 有缓存且不强制刷新时，直接显示缓存
        state = state.copyWith(
          chapters: cachedChapters,
          isLoading: false,
        );
        _updateTotalPages();
        return;
      }

      // 没有缓存时，自定义小说没有书源，直接设置空状态
      if (cachedChapters.isEmpty && novel.url.startsWith('custom://')) {
        state = state.copyWith(
          chapters: [],
          isLoading: false,
        );
        _updateTotalPages();
        return;
      }

      // 从书源获取
      await _refreshChaptersFromBackend(
        forceRefresh: forceRefresh,
        epoch: epoch,
        request: request,
      );
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '加载章节列表失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.ui,
        tags: ['chapter-list'],
      );
      if (!_isCurrentChapterRequest(epoch, request)) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: _exceptionUserMessage(e),
      );
    }
  }

  /// 从书源刷新章节列表。
  ///
  /// 确认对话框等交互由调用方 UI 层在调用前完成，本方法只负责数据刷新；
  /// 无论成功失败都会结束 isLoading，不存在提前 return 留下 loading 的路径。
  Future<void> _refreshChaptersFromBackend({
    bool forceRefresh = false,
    required int epoch,
    required int request,
  }) async {
    final chapterLoader = ref.read(chapterLoaderProvider);

    // 对于本地创建的小说，不需要从后端获取，直接从数据库加载
    if (novel.url.startsWith('custom://')) {
      try {
        // 从数据库加载用户创建的章节
        final chapters = await chapterLoader.loadChapters(novel.url);
        if (!_isCurrentChapterRequest(epoch, request)) return;
        state = state.copyWith(
          chapters: chapters,
          isLoading: false,
        );
        _updateTotalPages();
      } catch (e, stackTrace) {
        LoggerService.instance.e(
          '加载自定义小说章节失败: $e',
          stackTrace: stackTrace.toString(),
          category: LogCategory.ui,
          tags: ['chapter-list'],
        );
        if (!_isCurrentChapterRequest(epoch, request)) return;
        state = state.copyWith(
          isLoading: false,
          errorMessage: _exceptionUserMessage(e),
        );
      }
      return;
    }

    try {
      // 从后端获取最新章节列表
      LoggerService.instance.d(
        '章节列表缓存未命中/强制刷新，从后端获取: novel=${novel.title}',
        category: LogCategory.ui,
        tags: ['provider', 'chapter-list', 'backend_fetch_start'],
      );
      final updatedChapters = await chapterLoader.refreshFromBackend(
        novel.url,
        forceRefresh: forceRefresh,
      );
      if (!_isCurrentChapterRequest(epoch, request)) return;

      if (updatedChapters.isNotEmpty) {
        LoggerService.instance.i(
          '章节列表后端获取成功: novel=${novel.title} count=${updatedChapters.length}',
          category: LogCategory.ui,
          tags: ['provider', 'chapter-list', 'backend_fetch_success'],
        );
        state = state.copyWith(
          chapters: updatedChapters,
          isLoading: false,
        );
        _updateTotalPages();
      } else {
        state = state.copyWith(
          isLoading: false,
          errorMessage: '未能获取章节列表',
        );
      }
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '刷新章节列表失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.ui,
        tags: ['chapter-list'],
      );
      // 如果已经有缓存数据，不切换到错误态（保留已加载列表），
      // 但必须结束 loading，只 Toast 提示用户刷新失败
      if (!_isCurrentChapterRequest(epoch, request)) return;
      if (state.chapters.isNotEmpty) {
        state = state.copyWith(isLoading: false);
        ToastUtils.showWarning(_exceptionUserMessage(e));
      } else {
        state = state.copyWith(
          isLoading: false,
          errorMessage: _exceptionUserMessage(e),
        );
      }
    }
  }

  /// 刷新书架状态（供外部级联移除后同步 state.isInBookshelf）
  Future<void> refreshBookshelfStatus() => _checkBookshelfStatus(_epoch);

  /// 检查书架状态
  Future<void> _checkBookshelfStatus(int epoch) async {
    final novelRepository = ref.read(novelRepositoryProvider);
    try {
      final isInBookshelf = await novelRepository.isInBookshelf(novel.url);
      if (!_isCurrent(epoch)) return;
      state = state.copyWith(isInBookshelf: isInBookshelf);
      LoggerService.instance.d(
        '书架状态检查完成: isInBookshelf=$isInBookshelf',
        category: LogCategory.database,
        tags: ['provider', 'chapter-list', 'bookshelf-status'],
      );
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '检查书架状态失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['provider', 'chapter-list', 'bookshelf-status'],
      );
    }
  }

  /// 加载最后阅读章节
  Future<void> _loadLastReadChapter(int epoch) async {
    final chapterLoader = ref.read(chapterLoaderProvider);
    try {
      final lastReadIndex = await chapterLoader.loadLastReadChapter(novel.url);
      if (!_isCurrent(epoch)) return;
      state = state.copyWith(lastReadChapterIndex: lastReadIndex);
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '获取上次阅读章节失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.ui,
        tags: ['chapter-list'],
      );
    }
  }

  /// 计算总页数
  void _updateTotalPages() {
    if (state.chapters.isEmpty) {
      state = state.copyWith(totalPages: 1);
    } else {
      final totalPages =
          (state.chapters.length / ChapterConstants.chaptersPerPage).ceil();
      state = state.copyWith(totalPages: totalPages);
    }
  }

  /// 刷新章节列表
  ///
  /// [forceRefresh] 为 true 时强制从书源重新抓取（走 headless WebView，耗时），
  /// 否则优先使用本地缓存。确认对话框等交互由 UI 层在调用前完成。
  Future<void> refreshChapters({bool forceRefresh = false}) async {
    await _loadChapters(forceRefresh: forceRefresh);
  }

  /// 切换书架状态
  ///
  /// 写路径走 [BookshelfMutationNotifier.toggleBookshelf]（统一 invalidate
  /// 书架查询 family）。本 Notifier 仍需随后调用 [_checkBookshelfStatus]
  /// 刷新 `state.isInBookshelf`——ChapterList 的 UI 按钮依赖此字段，
  /// 而 BookshelfMutationNotifier 只负责书架列表的失效，不会回写本 state。
  Future<void> toggleBookshelf() async {
    final epoch = _epoch;
    final novelUrl = novel.url;
    final repository = ref.read(novelRepositoryProvider);
    final mutation = ref.read(bookshelfMutationProvider.notifier);
    final resolved = await repository.getNovelByUrl(novelUrl);
    if (!_isCurrent(epoch)) return;
    await mutation.toggleBookshelf(resolved ?? novel);
    if (!_isCurrent(epoch)) return;

    LoggerService.instance.i(
      '切换书架状态: novel=${resolved?.title ?? novel.title} → isInBookshelf=${!state.isInBookshelf}',
      category: LogCategory.ui,
      tags: ['provider', 'chapter-list', 'toggle_bookshelf'],
    );

    await _checkBookshelfStatus(epoch);
  }

  /// 清除缓存
  Future<void> clearCache() async {
    try {
      // 走 ChapterMutationNotifier 收口：写库 + bump signal 触发 softReload
      // （getCachedNovelChapters 的 LEFT JOIN 会返回 isCached=false）
      await ref
          .read(chapterMutationProvider.notifier)
          .deleteCachedChapters(novel.url);
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '清除缓存失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.ui,
        tags: ['chapter-list'],
      );
      rethrow;
    }
  }

  /// 切换重排模式
  void toggleReorderingMode() {
    state = state.copyWith(
      isReorderingMode: !state.isReorderingMode,
    );
  }

  /// 跳转到指定页码
  void goToPage(int page) {
    if (page < 1 || page > state.totalPages) return;

    state = state.copyWith(currentPage: page);
  }

  /// 更新章节缓存状态（用于预加载进度监听）
  ///
  /// 直接更新对应 Chapter 的 isCached 字段。预加载每完成一章触发一次。
  void updateChapterCacheStatus(String chapterUrl, bool isCached) {
    final updatedChapters = state.chapters.map((c) {
      if (c.url == chapterUrl) {
        return c.copyWith(isCached: isCached);
      }
      return c;
    }).toList();
    state = state.copyWith(chapters: updatedChapters);
  }

  /// 重排章节
  Future<void> reorderChapters(int oldIndex, int newIndex) async {
    final reorderController = ref.read(chapterReorderControllerProvider);

    final reorderedChapters = reorderController.onReorder(
      oldIndex: oldIndex,
      newIndex: newIndex,
      chapters: state.chapters,
    );

    state = state.copyWith(chapters: reorderedChapters);

    LoggerService.instance.i(
      '章节重排: novel=${novel.title} oldIndex=$oldIndex newIndex=$newIndex',
      category: LogCategory.ui,
      tags: ['provider', 'chapter-list', 'reorder'],
    );

    // 保存重排后的顺序到数据库
    await _saveReorderedChapters();
  }

  /// 保存重排后的章节顺序
  Future<void> _saveReorderedChapters() async {
    try {
      // 走 ChapterMutationNotifier 收口：写库 + bump signal 触发 softReload
      // （softReload 重读 chapters 替换 state，无需再手动 _loadChapters）
      await ref
          .read(chapterMutationProvider.notifier)
          .updateChaptersOrder(novel.url, state.chapters);
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '保存章节顺序失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.ui,
        tags: ['chapter-list'],
      );
      rethrow;
    }
  }

  /// 刷新章节缓存状态（轻量级，仅从本地数据库刷新 isCached）
  ///
  /// 用户从阅读页面返回时，阅读期间新缓存的章节需要更新标记。
  /// 只读取本地数据库的 getCachedNovelChapters（LEFT JOIN），
  /// 不触发网络请求，不重置 loading/分页等其他状态。
  Future<void> refreshCacheStatus() async {
    final epoch = _epoch;
    final request = ++_chapterRequestSequence;
    final chapterLoader = ref.read(chapterLoaderProvider);
    try {
      final freshChapters = await chapterLoader.loadChapters(novel.url);
      if (!_isCurrentChapterRequest(epoch, request)) return;
      state = state.copyWith(chapters: freshChapters);
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '刷新缓存状态失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.ui,
        tags: ['chapter-list', 'refresh-cache-status'],
      );
    }
  }

  /// 软刷新：重读 chapters 替换 state.chapters，不动其它 UI 状态。
  ///
  /// 由 [chapterMutationSignalProvider] 的 listen 回调触发——
  /// [ChapterMutationNotifier] 写库成功后 bump tick，本方法重读本地 DB
  /// 拿到最新章节列表替换 state.chapters，重算 totalPages（章节增删后变化）。
  ///
  /// **保留**：`currentPage`（除非超出新 totalPages，回退到末页）、`isLoading`
  /// （避免闪 loading）、`isReorderingMode`（不打断排序）、`isInBookshelf`
  /// （走 bookshelfMutation 自己的 invalidate 路径）、`lastReadChapterIndex`。
  ///
  /// 不用 `ref.invalidate(chapterListProvider)`：family by Novel + Novel 无 ==
  /// 会导致全 family rebuild，重置 currentPage=1 / 退出重排模式（UX 跳页）。
  ///
  /// 静默失败：异常仅记日志，不打断用户当前操作，下次 bump 再试。
  Future<void> softReload() async {
    final epoch = _epoch;
    final request = ++_chapterRequestSequence;
    final chapterLoader = ref.read(chapterLoaderProvider);
    try {
      final fresh = await chapterLoader.loadChapters(novel.url);
      if (!_isCurrentChapterRequest(epoch, request)) return;
      state = state.copyWith(chapters: fresh);
      _updateTotalPages();
      // 章节删光或总数减少导致当前页越界时，回退到末页
      if (state.currentPage > state.totalPages) {
        state = state.copyWith(currentPage: state.totalPages);
      }
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '软刷新章节列表失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.ui,
        tags: ['chapter-list', 'soft-reload', 'failed'],
      );
    }
  }

  /// 重新加载最后阅读位置
  Future<void> reloadLastReadChapter() => _loadLastReadChapter(_epoch);
}

/// 旧 Novel family 兼容入口；新代码应使用 [chapterListByUrlProvider]。
@riverpod
class ChapterList extends _$ChapterList with ChapterListLogic {
  @override
  ChapterListState build(Novel novel) => initialize(novel);
}

/// 稳定 URL family 的 Notifier。
class ChapterListByUrl
    extends AutoDisposeFamilyNotifier<ChapterListState, String>
    with ChapterListLogic {
  late final Novel _novel = Novel(
    title: '',
    author: '',
    url: arg,
  );

  @override
  Novel get novel => _novel;

  @override
  ChapterListState build(String novelUrl) {
    assert(arg == novelUrl);
    return initialize(_novel);
  }
}

/// 以稳定 novelUrl 为 key 的章节列表 provider。
///
/// 作品页只依赖 URL，Novel 对象因书架刷新被替换时不会重建章节状态。
/// 保留下方旧 `chapterListProvider` 兼容尚未迁移的调用方；待主会话运行
/// build_runner 后可把生成签名正式切换为 String 并移除旧入口。
final chapterListByUrlProvider = AutoDisposeNotifierProviderFamily<
    ChapterListByUrl, ChapterListState, String>(
  ChapterListByUrl.new,
  name: r'chapterListByUrlProvider',
);

/// 预加载进度监听 Provider
///
/// 监听 PreloadService 的进度更新
@riverpod
Stream<PreloadProgressUpdate> preloadProgress(Ref ref, Novel novel) {
  final preloadService = ref.watch(preloadServiceProvider);

  return preloadService.progressStream
      .where((update) => update.novelUrl == novel.url);
}

/// 稳定 URL 版预加载进度监听，供作品页使用。
final preloadProgressByUrlProvider = StreamProvider.autoDispose
    .family<PreloadProgressUpdate, String>((ref, novelUrl) {
  final preloadService = ref.watch(preloadServiceProvider);
  return preloadService.progressStream
      .where((update) => update.novelUrl == novelUrl);
});
