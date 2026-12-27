/// Reader Screen - 阅读器主屏幕
///
/// 职责：
/// - 章节内容加载和显示
/// - 阅读进度管理
/// - 用户交互处理
/// - 章节导航控制
///
/// 架构：
/// - 使用 ReaderContentController 处理章节内容加载
/// - 使用 ReaderConcatController 处理无限滚动拼接（块几何缓存/回收/锚点）
/// - 使用 AutoScrollMixin 处理自动滚动
///
/// 依赖：
/// - ReaderContentController (lib/controllers/reader_content_controller.dart)
/// - ReaderConcatController (lib/controllers/reader_concat_controller.dart)
/// - AutoScrollMixin (lib/mixins/reader/auto_scroll_mixin.dart)
///
/// 状态管理：
/// - 使用 Riverpod 管理全局设置（字体大小、滚动速度、编辑模式）
/// - 使用 Controller 管理本地状态（内容、交互、拼接块）

library;

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../core/constants/app_motion.dart';
import '../models/novel.dart';
import '../models/chapter.dart';
import '../models/search_result.dart';
import '../core/providers/side_story_providers.dart'; // 本章番外角标计数
import '../screens/side_story_list_screen.dart'; // 本章番外列表页
import '../services/novel_agent/agent_scenario.dart'; // ScenarioIds：FAB 显式声明 writing 场景
import '../mixins/reader/auto_scroll_mixin.dart';
import '../widgets/reader/reader_chapter_segment.dart'; // 正文分段/扁平布局
import '../widgets/reader/paragraph_metrics.dart'; // 段落排版度量（测高取宽）
import '../widgets/reader/chapter_block_measurer.dart'; // 拼接章节 TextPainter 测高
import '../widgets/reader/reader_scroll_controller.dart'; // 同帧滚动补偿
import '../widgets/theme_mode_dialog.dart'; // 主题模式选择对话框（亮色/暗色/跟随系统）
import '../widgets/reader_action_buttons.dart'; // 新增导入
import '../widgets/reader/reader_app_bar.dart'; // ReaderAppBar组件
import '../widgets/reader/reader_bottom_bar.dart'; // UI 2.0 底栏/顶栏/伴读胶囊
import '../widgets/reader/reader_content_view.dart'; // ReaderContentView组件
import '../widgets/reader/reader_page_view.dart'; // UI 2.0 分页表面
import '../widgets/reader/reader_paged_content.dart'; // 分页正文加载壳
import '../widgets/reader/reader_companion_panel.dart'; // 伴读面板过渡容器
import '../widgets/reader/reader_scroll_progress.dart'; // 滚动模式细进度线
import '../widgets/reader/reader_settings_sheet.dart'; // UI 2.0 Aa 设置面板
import '../widgets/reader/reader_toc_drawer.dart'; // UI 2.0 目录抽屉
import '../core/theme/reader_palette.dart'; // 阅读背景（独立于 App 主题）
import '../models/reader_display_settings.dart'; // 阅读显示设置（Aa 面板）
import '../models/reading_anchor.dart'; // 章内阅读位置锚点
import '../widgets/reader/reader_error_view.dart'; // ReaderErrorView组件
import '../utils/toast_utils.dart';
import '../controllers/reader_content_controller.dart';
import '../controllers/reader_concat_controller.dart';
import '../services/logger_service.dart';
import '../utils/error_helper.dart';
import '../utils/haptic_feedback.dart';
import '../utils/reading_anchor_math.dart';
// Riverpod Providers
import '../core/providers/services/network_service_providers.dart';
import '../core/providers/bookshelf_mutation_provider.dart';
import '../core/providers/chapter_mutation_provider.dart';
import '../core/providers/database_providers.dart';
import '../core/providers/reader_settings_state.dart';
import '../core/providers/reader_edit_mode_provider.dart';
import '../core/providers/reader_state_providers.dart'; // 新增：细粒度状态Provider
import '../core/providers/reading_context_providers.dart';
import '../widgets/agent_chat/agent_floating_button.dart';
import '../widgets/agent_chat/agent_chat_launcher_entry.dart'; // 按标注重写仍用专用场景弹窗
import '../widgets/agent_chat/companion_panel.dart';
import '../widgets/reader/version_history_sheet.dart';
import '../models/chapter_version.dart';
import '../models/reader_mark.dart'; // 划词标注（划线/想法/AI 批注）
import '../models/paragraph_annotation.dart'; // 标注重写链路的标注形状（P2 装配载体）
import '../models/reader_bookmark.dart'; // 阅读书签（按章 toggle）
import '../utils/sentence_selector.dart'; // 长按选句边界
import '../widgets/reader/selection_menu.dart'; // 划词胶囊菜单
import '../widgets/reader/mark_bubble.dart'; // 批注气泡（写想法）
import '../core/providers/reader_mark_signal_providers.dart'; // 划词标注刷新信号
import '../core/providers/scenario_sessions_provider.dart'; // 标注重写场景会话
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';

class ReaderScreen extends ConsumerStatefulWidget {
  final Novel novel;
  final Chapter chapter;
  final List<Chapter> chapters;
  final ChapterSearchResult? searchResult;

  const ReaderScreen({
    super.key,
    required this.novel,
    required this.chapter,
    required this.chapters,
    this.searchResult,
  });

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

// ============ State Fields ============
class _ReaderScreenState extends ConsumerState<ReaderScreen>
    with TickerProviderStateMixin, AutoScrollMixin {
  final ReaderScrollController _scrollController = ReaderScrollController();

  // ========== 新增：ReaderContentController ==========
  late ReaderContentController _contentController;

  // ========== 便捷访问器（向后兼容） ==========
  // ⚠️ 注意：这些 getter 使用 ref.read()，不会触发 UI 重建
  // 在 build() 方法中应该使用 ref.watch() 直接监听 Provider
  String get _errorMessage => _contentController.errorMessage;

  // ========== 计算属性 ==========
  /// 当前章节索引（避免重复查找）
  int get _currentChapterIndex =>
      widget.chapters.indexWhere((c) => c.url == _currentChapter.url);

  late Chapter _currentChapter;

  // 文字亮度 0.0=最暗, 1.0=最亮（默认）
  // 以下设置项统一从 readerSettingsStateNotifierProvider 即时读取（getter），
  // 避免在 build 中给可变字段赋值产生副作用（build 期间修改 State 成员）。
  // 滚动模式字号与 Aa 面板/per-novel 设置同源：此前读 legacy fontSize，
  // Aa 面板只写 perNovel → 滚动模式改字号正文不更新（审计 2026-12-23）。
  double get _fontSize => _effectiveDisplaySettings.fontSize;

  double get _textBrightness =>
      ref.read(readerSettingsStateNotifierProvider).value?.textBrightness ??
      1.0;

  // 滚动速度倍数，1.0为默认速度（供 AutoScrollMixin 使用）
  double get _scrollSpeed =>
      ref.read(readerSettingsStateNotifierProvider).value?.scrollSpeed ?? 1.0;

  // ========== P2 划词：选区状态与划词标注 ==========

  /// 各章节的划词标注列表（key = 章节 URL；正文划线标记/按批注重写数据源）
  final Map<String, List<ReaderMark>> _marksByChapter = {};

  /// 当前活跃选区（trim 后段落文本坐标；null = 无）
  ({
    String chapterUrl,
    int paragraphIndex,
    int start,
    int end,
    String text,
  })? _activeSelection;

  /// 划词胶囊菜单句柄（清选区/切章/退出时关闭）
  SelectionMenuHandle? _selectionMenuHandle;

  /// root Overlay 气泡关闭句柄（退出页面/清选区时必须摘除，防跨页残留）
  VoidCallback? _noteBubbleClose;
  VoidCallback? _markBubbleClose;

  // UI 2.0 P4：伴读面板直接嵌入阅读器 Stack（不用 root Overlay，
  // 避免与划词菜单/路由 Overlay 叠层导致输入框被裁）。
  bool _companionVisible = false;
  String? _companionDraft;
  final _companionHeight = ValueNotifier<double>(0.56);

  /// 当前章的划词标注列表
  List<ReaderMark> get _currentMarks =>
      _marksByChapter[_currentChapter.url] ?? const [];

  Map<int, List<ReaderMark>> _marksForChapter(String chapterUrl) {
    final List<ReaderMark> list = _marksByChapter[chapterUrl] ?? const [];
    if (list.isEmpty) return const {};
    final Map<int, List<ReaderMark>> map = <int, List<ReaderMark>>{};
    for (final ReaderMark m in list) {
      (map[m.paragraphIndex] ??= []).add(m);
    }
    return map;
  }

  /// 当前章的阅读书签（null = 未加；底栏书签按钮态）
  ReaderBookmark? _currentChapterBookmark;

  /// 书签·笔记列表跳转的待定位锚点（切章排版完成后由 onPagesReady 消费）
  ({int paragraphIndex, double ratio})? _pendingAnchorJump;

  /// 各章节挂载的番外数量（本章番外角标数据源）。
  /// build 中由 sideStoryCountsProvider 刷新（valueOrNull 为空时保持旧值）。
  Map<String, int> _sideStoryCounts = const {};

  // ========== 沉浸模式（点击正文切换 UI 显隐） ==========
  bool _isChromeVisible = true;

  // ========== UI 2.0 分页模式 ==========
  /// 分页表面控制器（锚点换算 / 程序化跳页）
  final ReaderPageViewController _pageCtrl = ReaderPageViewController();

  /// 入场锚点（继续阅读恢复；仅分页模式消费，滚动模式走 concat 恢复）
  ReadingAnchor? _pagedInitialAnchor;

  /// 入场恢复提示待展示（首次页面落定时弹出，与滚动模式文案一致）
  bool _pagedAnchorToastPending = false;

  /// 当前分页入场锚点是否来自「继续阅读」入口恢复（仅此弹恢复提示；
  /// 模式切换/书签跳转不弹）。
  bool _pagedAnchorEntryRestore = false;

  /// 分页模式搜索结果待定位（首次排版完成后消费一次）
  bool _pagedSearchJumpPending = true;

  /// 滚动模式待恢复锚点（分页→滚动切换或目录跨章书签跳转）
  ReadingAnchor? _pendingScrollRestoreAnchor;

  /// 回退切章后跳到末页（上一章的最后一页），onPagesReady 时消费
  bool _pagedJumpLastOnReady = false;

  /// 分页进度/锚点落库节流定时器（避免每翻一页就写库+invalidate 书架）
  Timer? _pagedPersistTimer;

  /// 系统栏配色只应用一次（背景切换/日夜切换时再应用）
  bool _systemChromeApplied = false;

  /// 最近一次成功展示的分页内容；切章加载时保留旧页，避免全屏 spinner。
  String? _pagedRenderedChapterKey;
  String? _pagedRenderedContent;
  List<String> _pagedRenderedParagraphs = const [];
  int _pagedRenderedChapterIndex = 0;

  /// 分页落定触感去重：首次入场不震动，拖拽过程只在实际翻页后触发一次。
  bool _hasPagedSettled = false;
  String? _lastPagedSettledChapter;
  int? _lastPagedSettledPage;
  int _pagedDisplayedPage = 0;

  /// 章节加载世代：切章/刷新后，旧请求完成不得再执行当前章的副作用。
  int _navigationGeneration = 0;

  /// 全文编辑控制器由阅读页持有，保存时直接读取最新文本，避免 300ms
  /// debounce 尚未触发导致最后一段输入丢失。
  final TextEditingController _fullTextEditController = TextEditingController();

  /// build 时同步（deactivate 兜底写锚点按此分流）
  bool _isPagedMode = false;

  /// 有效显示设置（per-novel 覆盖 ⊕ 全局默认；加载未完成回落内置默认）
  ReaderDisplaySettings get _effectiveDisplaySettings =>
      ref
          .read(readerSettingsStateNotifierProvider)
          .valueOrNull
          ?.effective(widget.novel.url) ??
      const ReaderDisplaySettings();

  /// 入场锚点装载（分页模式恢复入口；滚动模式忽略此字段）
  Future<void> _loadPagedInitialAnchor() async {
    // 搜索结果跳转优先：不恢复旧锚点、不弹“已回到上次阅读位置”。
    if (widget.searchResult != null) return;
    try {
      final anchor = await ref
          .read(novelRepositoryProvider)
          .getLastReadAnchor(widget.novel.url);
      if (!mounted ||
          anchor == null ||
          _currentChapter.url != widget.chapter.url) {
        return;
      }
      if (anchor.chapterUrl != widget.chapter.url) return;
      setState(() {
        _pagedInitialAnchor = anchor;
        _pagedAnchorEntryRestore = true;
      });
    } catch (e) {
      LoggerService.instance.w(
        '分页入场锚点读取失败: $e',
        category: LogCategory.ui,
        tags: ['reader', 'anchor', 'paged'],
      );
    }
  }

  /// ReaderPageView 真正应用了入场锚点后回调：消费一次性锚点，
  /// 仅“继续阅读”入场恢复才安排恢复提示（锚点未应用则不提示）。
  void _onPagedInitialAnchorApplied() {
    final bool shouldToast = _pagedAnchorEntryRestore;
    _pagedInitialAnchor = null;
    _pagedAnchorEntryRestore = false;
    if (!shouldToast) return;
    _pagedAnchorToastPending = true;
    // 锚点晚于首帧到达时首次 settle 已发生：下一帧补提示（若同帧
    // _onPagedPageSettled 已消费 pending 则自动跳过）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pagedAnchorToastPending) return;
      _pagedAnchorToastPending = false;
      ToastUtils.showInfo('已回到上次阅读位置', context: context);
    });
  }

  /// 分页模式：按搜索结果的正文字符偏移换算锚点并跳页。
  void _jumpToSearchMatchPaged(ChapterSearchResult result, String content) {
    final int absoluteOffset = result.firstMatchAbsoluteOffset ?? 0;
    final anchor = ReadingAnchorMath.anchorForCharOffset(
      chapterUrl: result.chapterUrl,
      content: content,
      charOffset: absoluteOffset,
    );
    if (anchor == null) return;
    _pageCtrl.jumpToAnchor(anchor, _currentChapter.url);
    if (mounted) {
      ToastUtils.showInfo(
        result.matchCount > 0
            ? '已跳转到匹配位置 (${result.matchCount}处匹配)'
            : '已打开匹配章节 ${result.chapterTitle}',
        context: context,
      );
    }
  }

  /// 应用阅读器系统栏配色（状态栏图标随阅读背景明暗）。
  void _applyReaderSystemChrome(ReaderBackground bg) {
    SystemChrome.setSystemUIOverlayStyle(bg.systemOverlayStyle.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: bg.bgColor,
      systemNavigationBarIconBrightness:
          bg.isDark ? Brightness.light : Brightness.dark,
    ));
  }

  /// 阅读器屏幕常亮。平台调用失败时静默降级，不影响阅读。
  Future<void> _setWakelock(bool enabled) async {
    try {
      if (enabled) {
        await WakelockPlus.enable();
      } else {
        await WakelockPlus.disable();
      }
    } catch (e) {
      LoggerService.instance.w(
        '阅读器常亮设置失败: $e',
        category: LogCategory.ui,
        tags: ['reader', 'wakelock'],
      );
    }
  }

  /// 工具栏/底栏覆盖层淡入淡出时长。
  static const Duration _chromeFadeDuration = AppMotion.base;

  // ========== 无限滚动拼接控制器 ==========
  /// 章节块列表、块几何缓存（块高/起点偏移）、顶/底边缘拼接、当前章检测、
  /// 块窗口回收与章内阅读锚点（采样/落库/恢复跳转）全部由它持有。
  /// 本 State 经其只读快照渲染 build 产物，经其显式方法变更拼接状态。
  late ReaderConcatController _concat;

  // ========== 章内锚点装载时序 ==========
  /// 首次内容加载完成时是否尝试恢复锚点（切章/刷新/搜索跳转不恢复）。
  /// 与搜索跳转互斥的装载决策，属阅读页时序，不属拼接控制器。
  bool _anchorRestorePending = true;

  // ========== 按标注重写（annotation_rewrite 场景会话驱动）==========
  /// 改写 agent 正在运行（本地态；用于控制 FAB 显示转圈 + 防重复点击）。
  /// 实际跑动状态由 [ScenarioSession.isRunning] 提供，过程可在 agent 对话窗口查看。
  bool _isRewriteRunning = false;

  /// 本次改写锁定的章节（启动时快照）。
  /// 用户改写期间可原地切章（_currentChapter 会变），清理标注 / 内容 diff /
  /// 成功 banner 都必须对准启动时的章节，不能用实时 _currentChapter。
  String? _rewriteChapterUrl;
  String? _rewriteChapterTitle;

  // 段落级延迟揭示动画：
  // - agent 写库 → ref.listen diff 新旧段落 → 变化段落登记到 _pendingReveals
  //   （_pendingOldTexts 存该段落改写前的文本，用于动画前的占位显示）
  // - 显示层对该段落保留旧文本；滚动进入视口后 ParagraphWidget 启动
  //   淡出+打字机，播完回调 onParagraphRevealComplete 撤销登记
  // - 切章/退出即丢（不持久化），重新进入直接显示新文本
  final Map<int, String> _pendingReveals = {};
  final Map<int, String> _pendingOldTexts = {};

  // 重写完成后顶部 banner（5s 自动消失）
  bool _showRewriteBanner = false;
  Timer? _bannerTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_setWakelock(true));

    _currentChapter = widget.chapter;

    // ========== 加载持久化设置 ==========
    // 设置会在 ReaderSettingsStateNotifier 中自动加载
    // 我们通过 ref.watch 在 build 方法中获取

    // ========== 初始化 ReaderContentController ==========
    // 新版本：不再需要onStateChanged回调，状态通过Riverpod Provider自动管理
    _contentController = ReaderContentController(
      ref: ref,
      chapterRepository: ref.read(chapterRepositoryProvider),
      headlessService: ref.read(headlessWebViewContentServiceProvider),
      isMounted: () => mounted,
    );

    // ========== 初始化 ReaderConcatController（无限滚动拼接 + 锚点） ==========
    // 拼接块状态由控制器持有；需要重建 UI 时经 setState 回调回到本 State，
    // mounted 判断/当前章/章节列表/块内容加载也以回调形式注入。
    _concat = ReaderConcatController(
      ref: ref,
      scrollController: _scrollController,
      isMounted: () => mounted,
      setState: (fn) => setState(fn),
      currentChapter: () => _currentChapter,
      chapters: () => widget.chapters,
      novelUrl: () => widget.novel.url,
      loadBlockContent: _loadBlockContent,
      onCurrentChapterDetected: _setCurrentChapter,
      onAppendApplied: resumeAutoScrollIfIntended,
      measureBlockHeight: _measureConcatBlockHeight,
    );

    // 初始化自动滚动控制器
    initAutoScroll(scrollController: _scrollController);

    // 滚动监听：无限滚动的当前章检测 + 顶/底边缘拼接触发 + 锚点采样
    _scrollController.addListener(_concat.handleScrollChanged);

    // 设置 Agent 阅读上下文（小说 + 章节）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(readingContextProvider.notifier).state = ReadingContext(
          novelTitle: widget.novel.title,
          chapterTitle: widget.chapter.title,
          novelUrl: widget.novel.url,
          chapterUrl: widget.chapter.url,
        );
      }
    });

    // 首次装载延后一帧：loadChapter 的同步段会写 Riverpod state，
    // initState 的 build 期直接写会触发 debug 断言（release 无断言，
    // debug 下整链失败 → 首屏空正文「章节内容为空」）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadInitialContent();
      // 分页模式入场锚点（滚动模式无副作用：字段不被消费）
      unawaited(_loadPagedInitialAnchor());
    });
  }

  /// 首次加载章节内容
  Future<void> _loadInitialContent() async {
    try {
      // 初始加载时不重置滚动位置，以保持搜索匹配跳转行为
      await _loadChapterContent(resetScrollPosition: false);
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '首次加载章节内容失败',
        stackTrace: stackTrace.toString(),
        category: LogCategory.cache,
        tags: ['initialization', 'load-content'],
      );
    }
  }

  // ========== 以下方法已迁移到 ReaderContentController ==========

  @override
  void deactivate() {
    // deactivate 发生在组件树卸载/重组阶段，不能同步修改 Provider；先捕获
    // 全局 StateProvider 的 notifier，帧末再清理，避免污染下一次 build。
    final readingContextNotifier = ref.read(readingContextProvider.notifier);
    final editModeNotifier = ref.read(readerEditModeProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      readingContextNotifier.state = const ReadingContext();
      editModeNotifier.setEnabled(false);
    });
    // 章内阅读位置兜底落库（节流窗口内的最后位置不丢；deactivate 阶段
    // ref 仍有效，写库异步完成即可，幂等写入无副作用）。
    // 仅在采样窗口已打开（用户本次真实滚动过）时写：重进不滚动就退出
    // 时无任何写入，离开时存好的锚点原样保留（否则会被进入首帧的
    // p=0 采样覆盖，恢复永远回到章首）。
    if (_concat.anchorTrackingOpen) {
      final anchor = _concat.lastReadingAnchor;
      if (anchor != null) {
        unawaited(_concat.writeReadingAnchor(anchor));
      }
    }
    // 分页模式兜底：取消耗时节流，立即落库当前页锚点+进度
    if (_isPagedMode) {
      _pagedPersistTimer?.cancel();
      _pagedPersistTimer = null;
      _persistPagedProgress();
    }
    super.deactivate();
  }

  @override
  void dispose() {
    unawaited(_setWakelock(false));
    disposeAutoScroll(); // 清理自动滚动资源（AutoScrollMixin）
    _scrollController.removeListener(_concat.handleScrollChanged);
    _scrollController.dispose();
    _fullTextEditController.dispose();
    _bannerTimer?.cancel();
    _pagedPersistTimer?.cancel();
    // 划词胶囊菜单/想法气泡/回看气泡挂在 root overlay，页面销毁前必须摘除
    _selectionMenuHandle?.dismiss();
    _noteBubbleClose?.call();
    _markBubbleClose?.call();
    _companionHeight.dispose();
    // 恢复系统状态栏/导航栏（沉浸模式可能隐藏了它们）
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

// ============ Chapter Content Loading ============
  Future<void> _loadChapterContent(
      {bool resetScrollPosition = true, bool forceRefresh = false}) async {
    final chapter = _currentChapter;
    final generation = ++_navigationGeneration;
    // 暂停预加载，释放 WebView 给阅读器使用
    final preloadService = ref.read(preloadServiceProvider);
    preloadService.pause();

    try {
      await _contentController.loadChapter(
        chapter,
        widget.novel,
        forceRefresh: forceRefresh,
        resetScrollPosition: resetScrollPosition,
      );
    } finally {
      // 恢复预加载
      preloadService.resume();
    }

    // 旧章请求可能在新章加载期间才完成：不得用新的 _currentChapter 执行
    // 标已读、标注加载、滚动定位与预加载等副作用。
    if (!mounted ||
        generation != _navigationGeneration ||
        _currentChapter.url != chapter.url) {
      return;
    }

    // 标记章节为已读（走 ChapterMutationNotifier 收口：写库 + bump signal
    // 触发章节列表已读高亮软刷新）
    await ref.read(chapterMutationProvider.notifier).markChapterAsRead(
          widget.novel.url,
          chapter.url,
        );
    if (!mounted ||
        generation != _navigationGeneration ||
        _currentChapter.url != chapter.url) {
      return;
    }

    // 加载当前章节的段落标注
    unawaited(_loadMarksFor(chapter));
    unawaited(_loadBookmarkFor(chapter));

    // 处理滚动位置（保留在 reader_screen 中，因为这涉及到 ScrollController）
    _handleScrollPosition(resetScrollPosition);

    // 启动预加载（保留在 reader_screen 中，因为这需要完整的章节列表）
    await _startPreloadingChapters();
  }

  /// 启动预加载章节（使用新的PreloadService）
  Future<void> _startPreloadingChapters() async {
    try {
      final currentIndex = _currentChapterIndex;
      if (currentIndex == -1) return;

      final chapterUrls = widget.chapters.map((c) => c.url).toList();

      LoggerService.instance.d(
        '触发预加载: 当前章节=${_currentChapter.title}, '
        '总章节数=${widget.chapters.length}, '
        '当前索引=$currentIndex',
        category: LogCategory.cache,
        tags: ['preload', 'chapter', 'start'],
      );

      // 使用PreloadService进行预加载（通过Provider获取）
      final preloadService = ref.read(preloadServiceProvider);
      await preloadService.enqueueTasks(
        novelUrl: widget.novel.url,
        novelTitle: widget.novel.title,
        chapterUrls: chapterUrls,
        currentIndex: currentIndex,
      );
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '预加载启动失败',
        stackTrace: stackTrace.toString(),
        category: LogCategory.cache,
        tags: ['preload', 'chapter'],
      );
    }
  }

  // 处理滚动位置的通用方法
  void _handleScrollPosition(bool resetScrollPosition) {
    // 如果有搜索结果，跳转到匹配位置（优先级最高，不做锚点恢复）
    if (widget.searchResult != null &&
        widget.searchResult!.chapterUrl == _currentChapter.url) {
      _anchorRestorePending = false;
      unawaited(_scrollToSearchMatch());
      return;
    }
    // 首次进入阅读页：尝试恢复上次章内阅读位置
    if (_anchorRestorePending) {
      _anchorRestorePending = false;
      unawaited(_restoreReadingAnchor());
    } else if (resetScrollPosition) {
      // 没有搜索结果且需要重置滚动位置时，滚动到顶部
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scrollController.hasClients) return;
        // 无限滚动视图下，当前章上方可能已拼接前序章节，
        // 重定位到当前章起点；起点不可测（尚未布局）则回退到 0
        final target = _concat.scrollOffsetOfChapterStart(_currentChapter.url);
        _scrollController.jumpTo(target ?? 0);
      });
    }
  }

  /// 滚动到搜索匹配位置
  ///
  /// 搜索结果的 matchPositions 是正文片段窗口内的相对坐标，直接拿它估算
  /// 滚动偏移坐标系就是错的；先经 contentOffsetBase 还原成整章绝对偏移，
  /// 再映射为段落锚点，复用 [_concat.restoreAnchor] 的迭代精确定位。
  Future<void> _scrollToSearchMatch() async {
    final result = widget.searchResult;
    if (result == null) return;

    // 等内容首帧布局完成（锚点迭代定位依赖已构建的 ListView）
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !_scrollController.hasClients) return;

    final rawContent = _concat.rawContentOf(result.chapterUrl);
    if (rawContent == null) {
      // 正文尚未进入拼接块：退回章首（起点未布局则回退 0）
      final target = _concat.scrollOffsetOfChapterStart(result.chapterUrl);
      _scrollController.jumpTo(target ?? 0);
      LoggerService.instance.w(
        '搜索跳转：正文未入拼接块，退回章首 ${result.chapterTitle}',
        category: LogCategory.ui,
        tags: ['reader', 'search', 'jump', 'fallback'],
      );
      return;
    }

    // 仅标题命中（无正文匹配）时落章首
    final absoluteOffset = result.firstMatchAbsoluteOffset ?? 0;
    final anchor = ReadingAnchorMath.anchorForCharOffset(
      chapterUrl: result.chapterUrl,
      content: rawContent,
      charOffset: absoluteOffset,
    );
    if (anchor == null) return;

    final restored = await _concat.restoreAnchor(anchor);
    if (!mounted) return;
    if (restored) {
      ToastUtils.showInfo(
        result.matchCount > 0
            ? '已跳转到匹配位置 (${result.matchCount}处匹配)'
            : '已打开匹配章节 ${result.chapterTitle}',
        context: context,
      );
    } else {
      LoggerService.instance.w(
        '搜索跳转未收敛: paragraphIndex=${anchor.paragraphIndex}',
        category: LogCategory.ui,
        tags: ['reader', 'search', 'jump', 'unconverged'],
      );
    }
  }

  /// 导航到指定章节（支持自动滚动状态保持）
  ///
  /// [targetChapter] 目标章节

// ============ Chapter Navigation ============
  Future<void> _navigateToChapter(
    Chapter targetChapter, {
    bool jumpToLastPage = false,
    ({int paragraphIndex, double ratio})? anchorJump,
  }) async {
    // 记录当前自动滚动状态
    final wasAutoScrolling = shouldAutoScroll;
    final targetUrl = targetChapter.url;

    // 重置章节块与拼接状态：导航是"单章视图"重建，拼接内容全部丢弃
    setState(() {
      _currentChapter = targetChapter;
      _currentChapterBookmark = null;
      _pagedDisplayedPage = 0;
      _hasPagedSettled = false;
      _activeSelection = null;
      // 显式切章到章首，不做章内位置恢复
      _anchorRestorePending = false;
      _pendingAnchorJump = anchorJump;
      _pagedJumpLastOnReady = jumpToLastPage;
      _pagedSearchJumpPending =
          widget.searchResult?.chapterUrl == targetChapter.url;
      // 旧入场锚点只属于初始章：切到别的章时清空，避免回到初始章时
      // 又意外跳回旧位置（锚点应由 onInitialAnchorApplied 一次性消费）。
      if (_pagedInitialAnchor?.chapterUrl != targetChapter.url) {
        _pagedInitialAnchor = null;
        _pagedAnchorEntryRestore = false;
      }
      _pendingScrollRestoreAnchor = null;
      _concat.resetForNavigation();
      // 切章即丢揭示登记（与原语义一致）
      _pendingReveals.clear();
      _pendingOldTexts.clear();
    });
    // 更新 Agent 阅读上下文中的章节信息
    ref.read(readingContextProvider.notifier).state = ReadingContext(
      novelTitle: widget.novel.title,
      chapterTitle: targetChapter.title,
      novelUrl: widget.novel.url,
      chapterUrl: targetChapter.url,
    );

    // 加载新章节内容
    try {
      await _loadChapterContent(resetScrollPosition: true);
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '切换章节失败: ${targetChapter.title}',
        stackTrace: stackTrace.toString(),
        category: LogCategory.cache,
        tags: ['navigation', 'chapter', 'failed'],
      );
      if (mounted) {
        ToastUtils.showError('章节加载失败，请重试', context: context);
      }
      return;
    }

    // 连续切章时，旧请求完成后不得恢复旧目标的自动滚动。
    if (!mounted || _currentChapter.url != targetUrl) return;
    // 如果之前处于自动滚动状态，则恢复自动滚动
    if (wasAutoScrolling) {
      // 延迟一帧确保UI已更新
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _currentChapter.url == targetUrl) {
          startAutoScroll();
          LoggerService.instance.d(
            '翻页后恢复自动滚动',
            category: LogCategory.ui,
            tags: ['navigation', 'auto-scroll', 'resume'],
          );
        }
      });
    }
  }

  void _goToPreviousChapter() {
    final currentIndex = _currentChapterIndex;
    if (currentIndex > 0) {
      _navigateToChapter(widget.chapters[currentIndex - 1]);
    } else {
      ToastUtils.showInfo('已经是第一章了', context: context);
    }
  }

  void _goToNextChapter() {
    final currentIndex = _currentChapterIndex;
    if (currentIndex != -1 && currentIndex < widget.chapters.length - 1) {
      _navigateToChapter(widget.chapters[currentIndex + 1]);
    } else {
      ToastUtils.showInfo('已经是最后一章了', context: context);
    }
  }

  // 刷新当前章节 - 删除本地缓存并重新获取最新内容
  // 注意：自动滚动相关方法已提取到 AutoScrollMixin
  // 注意：使用 startAutoScroll(), pauseAutoScroll(), stopAutoScroll(), toggleAutoScroll()

// ============ Content Refresh ============
  Future<void> _refreshChapter() async {
    // 先显示确认对话框
    final shouldRefresh = await showDialog<bool>(
      context: context,
      barrierDismissible: false, // 禁用空白区域点击关闭
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.refresh),
            SizedBox(width: 8),
            Text(
              '刷新章节',
              style: AppTypography.chapterTitle.copyWith(fontSize: 18),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '将从服务器重新获取最新内容并覆盖本地缓存。',
              style: AppTypography.bodyProse.copyWith(
                fontSize: 15,
                height: 1.6,
                color: context.appColors.ink,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '这可能会花费一些时间，请确认是否继续？',
              style: AppTypography.metaItalic.copyWith(
                color: context.appColors.inkSoft,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.primary,
              foregroundColor: Theme.of(context).colorScheme.onPrimary,
            ),
            child: const Text('确认刷新'),
          ),
        ],
      ),
    );

    if (shouldRefresh != true) return;

    // 调用重构后的加载方法，并强制刷新
    try {
      await _loadChapterContent(resetScrollPosition: true, forceRefresh: true);
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '刷新章节失败',
        stackTrace: stackTrace.toString(),
        category: LogCategory.cache,
        tags: ['reader', 'refresh', 'failed'],
      );
      if (mounted) ToastUtils.showError('刷新失败，请重试', context: context);
      return;
    }

    if (mounted && _errorMessage.isEmpty) {
      ToastUtils.showSuccess('章节已刷新到最新内容', context: context);
    }
  }

  // 处理菜单动作

// ============ Dialog Handlers ============
  void _handleMenuAction(String action) {
    switch (action) {
      case 'toc':
        _openToc(_effectiveDisplaySettings);
        break;
      case 'toggle_bookmark':
        _toggleBookmark();
        break;
      case 'companion':
        _openCompanionChat();
        break;
      case 'reader_settings':
        _showReaderSettingsSheet();
        break;
      case 'annotation_rewrite':
        _startAnnotationRewrite();
        break;
      case 'theme_mode':
        _showThemeModeDialog();
        break;
      case 'refresh':
        _refreshChapter();
        break;
      case 'version_history':
        _showVersionHistory();
        break;
      case 'create_snapshot':
        _createSnapshot();
        break;
      case 'side_story':
        _openSideStoryList();
        break;
    }
  }

  /// 打开本章番外列表（菜单入口；角标入口同样落到这里）。
  ///
  /// 用 [_currentChapter]（动态检测值）而非 widget.chapter（仅初始值）：
  /// 无限滚动拼接下用户滚到哪章，「本章」就是哪章。
  Future<void> _openSideStoryList() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SideStoryListScreen(
          novel: widget.novel,
          anchorChapterUrl: _currentChapter.url,
          anchorChapterTitle: _currentChapter.title,
        ),
      ),
    );
    // 番外列表/作品页可能覆盖或清空全局阅读上下文；返回阅读器时恢复
    // 当前书/章，保证伴读标题与工具目标仍指向正在读的书。
    if (!mounted) return;
    ref.read(readingContextProvider.notifier).state = ReadingContext(
      novelTitle: widget.novel.title,
      chapterTitle: _currentChapter.title,
      novelUrl: widget.novel.url,
      chapterUrl: _currentChapter.url,
    );
  }

  // 显示主题模式选择对话框（应用全局生效并持久化）
  void _showThemeModeDialog() {
    ThemeModeDialog.show(context, ref);
  }

  // 显示版本历史面板
  void _showVersionHistory() {
    VersionHistorySheet.show(
      context,
      chapterUrl: _currentChapter.url,
      chapterTitle: _currentChapter.title,
      novelUrl: widget.novel.url,
      onRestored: () {
        // 还原后重新加载章节内容
        _loadChapterContent(resetScrollPosition: false);
      },
    );
  }

  // 手动创建当前内容的快照
  Future<void> _createSnapshot() async {
    try {
      final contentState = ref.read(chapterContentStateNotifierProvider);
      if (contentState.currentChapter?.url != _currentChapter.url) {
        if (mounted) {
          ToastUtils.showError('章节已切换，请等待当前章节加载后再创建快照', context: context);
        }
        return;
      }
      final content = _contentController.content;
      if (content.isEmpty) {
        if (mounted) {
          ToastUtils.showError('当前章节内容为空，无法创建快照', context: context);
        }
        return;
      }

      final versionRepo = ref.read(chapterVersionRepositoryProvider);
      await versionRepo.saveVersion(ChapterVersion(
        chapterUrl: _currentChapter.url,
        content: content,
        source: 'manual_snapshot',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        contentLength: content.length,
      ));

      // 版本淘汰
      await versionRepo.evictOldestVersions(_currentChapter.url, maxCount: 5);

      if (mounted) {
        ToastUtils.showSuccess('快照已创建', context: context);
      }
    } catch (e, stackTrace) {
      if (!mounted) return;
      ErrorHelper.showErrorWithLog(
        context,
        '创建快照失败',
        stackTrace: stackTrace,
        category: LogCategory.database,
        tags: ['chapter_version', 'snapshot', 'failed'],
      );
    }
  }

// ========== P2 划词：长按选句 → 胶囊菜单 → 落库 ==========

  /// 加载章节的划词标注（key = 章节 URL）
  Future<void> _loadMarksFor(Chapter chapter) async {
    if (_marksByChapter.containsKey(chapter.url)) return;
    try {
      final repo = ref.read(readerMarkRepositoryProvider);
      final list = await repo.getForChapter(chapter.url);
      if (!mounted) return;
      setState(() => _marksByChapter[chapter.url] = list);
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '加载划词标注失败',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['reader_mark', 'load', 'failed'],
      );
    }
  }

  /// 滚动/分页共用的长按选句入口（[charOffset] 为 trim 后段落文本坐标）
  void _handleSentenceLongPress(String chapterUrl, int paragraphIndex,
      String paragraph, int charOffset, Offset globalPos) {
    // 已有选区 → 直接换选新句
    _clearSelection();
    final String text = paragraph.trim();
    final range = sentenceRangeAt(text, charOffset);
    if (range == null) return;
    final String selected = text.substring(range.start, range.end);
    triggerHapticTap();
    setState(() {
      _activeSelection = (
        chapterUrl: chapterUrl,
        paragraphIndex: paragraphIndex,
        start: range.start,
        end: range.end,
        text: selected,
      );
    });
    _selectionMenuHandle = showSelectionMenu(
      context: context,
      anchor: globalPos,
      onOutsideTap: _clearSelection,
      onCopy: () {
        Clipboard.setData(ClipboardData(text: selected));
        ToastUtils.showInfo('已复制到剪贴板', context: context);
        _clearSelection();
      },
      onHighlight: () {
        _saveSelectionMark(ReaderMarkKind.highlight, '');
        ToastUtils.showInfo('已划线', context: context);
      },
      onNote: () {
        // 保留选区（气泡期间高亮不消失），仅收起菜单
        _closeSelectionMenu();
        _noteBubbleClose?.call();
        _noteBubbleClose = showNoteBubble(
          context: context,
          anchor: globalPos,
          onSave: (note) {
            _noteBubbleClose = null;
            _saveSelectionMark(ReaderMarkKind.note, note);
            ToastUtils.showInfo('想法已保存', context: context);
          },
        );
      },
      onAskAI: () {
        final String quote = selected;
        _clearSelection();
        _refreshReadingContext(quote: quote);
        showCompanionPanel(
          context,
          quote: quote,
          initialDraft: '关于「$quote」：',
        );
      },
      onRewrite: () {
        _saveSelectionMark(ReaderMarkKind.ai, '已标记：交给 AI 按批注重写这一段。');
        ToastUtils.showInfo('已加入本章批注 · 点「伴读」查看', context: context);
      },
    );
  }

  /// 把当前选区落库（划线/想法/AI 批注），成功后清选区并更新内存缓存
  Future<void> _saveSelectionMark(ReaderMarkKind kind, String note) async {
    final sel = _activeSelection;
    if (sel == null) return;
    final repo = ref.read(readerMarkRepositoryProvider);
    final now = DateTime.now().millisecondsSinceEpoch;
    final mark = ReaderMark(
      novelUrl: widget.novel.url,
      chapterUrl: sel.chapterUrl,
      chapterIndex: _currentChapterIndex < 0 ? 0 : _currentChapterIndex,
      paragraphIndex: sel.paragraphIndex,
      selStart: sel.start,
      selEnd: sel.end,
      selectedText: sel.text,
      kind: kind,
      note: note,
      createdAt: now,
      updatedAt: now,
    );
    try {
      final newId = await repo.upsert(mark);
      if (!mounted) return;
      // upsert 命中已有选区时返回旧行 id：用返回 id 回填并按选区去重，
      // 避免内存列表出现「旧条目 + 无 id 新条目」重复高亮/幽灵条目。
      final saved = mark.copyWith(id: newId);
      bool sameKey(ReaderMark m) =>
          m.paragraphIndex == saved.paragraphIndex &&
          m.selStart == saved.selStart &&
          m.selEnd == saved.selEnd &&
          m.kind == saved.kind;
      final List<ReaderMark> list = [
        ...(_marksByChapter[sel.chapterUrl] ?? const <ReaderMark>[])
            .where((m) => m.id != newId && !sameKey(m)),
        saved,
      ]..sort((a, b) => a.paragraphIndex != b.paragraphIndex
          ? a.paragraphIndex - b.paragraphIndex
          : a.updatedAt - b.updatedAt);
      setState(() {
        _marksByChapter[sel.chapterUrl] = list;
        _activeSelection = null;
      });
      _selectionMenuHandle?.dismiss();
      ref.read(readerMarkSignalProvider(widget.novel.url).notifier).bump();
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '保存划词标注失败',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['reader_mark', 'save', 'failed'],
      );
      if (mounted) {
        ToastUtils.showError('保存失败，请重试', context: context);
      }
    }
  }

  /// 清除划词选区（关闭菜单/想法气泡 + 取消高亮）
  void _clearSelection() {
    _selectionMenuHandle?.dismiss();
    _noteBubbleClose?.call();
    _noteBubbleClose = null;
    if (_activeSelection == null) return;
    setState(() => _activeSelection = null);
  }

  // ========== P2 书签：按章 toggle（底栏第五项） ==========

  /// 加载当前章的书签（底栏按钮态）
  Future<void> _loadBookmarkFor(Chapter chapter) async {
    try {
      final repo = ref.read(readerBookmarkRepositoryProvider);
      final bm = await repo.getForChapter(widget.novel.url, chapter.url);
      // 快速切章时旧章查询可能晚返回：只接受仍是当前章的查询结果。
      if (!mounted || _currentChapter.url != chapter.url) return;
      setState(() => _currentChapterBookmark = bm);
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '加载阅读书签失败',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['reader_bookmark', 'load', 'failed'],
      );
    }
  }

  /// 底栏书签按钮：toggle 当前章（加入=记录当前锚点；再按=移除）
  Future<void> _toggleBookmark() async {
    final repo = ref.read(readerBookmarkRepositoryProvider);
    final Chapter chapter = _currentChapter;
    // 只认可归属当前章的书签态，避免旧章晚返回书签误判为当前章已收藏。
    final bool hasBookmark = _currentChapterBookmark?.chapterUrl == chapter.url;
    try {
      if (hasBookmark) {
        await repo.deleteForChapter(widget.novel.url, chapter.url);
        if (!mounted || _currentChapter.url != chapter.url) return;
        setState(() => _currentChapterBookmark = null);
        triggerHapticTap();
        ToastUtils.showInfo('已移除书签', context: context);
        return;
      }
      final anchor = _currentPageAnchor();
      final now = DateTime.now().millisecondsSinceEpoch;
      final bookmark = ReaderBookmark(
        novelUrl: widget.novel.url,
        chapterUrl: chapter.url,
        chapterIndex: _currentChapterIndex < 0 ? 0 : _currentChapterIndex,
        paragraphIndex: anchor?.paragraphIndex ?? 0,
        ratio: anchor?.paragraphRatio ?? 0,
        chapterTitle: chapter.title,
        createdAt: now,
      );
      await repo.upsert(bookmark);
      if (!mounted || _currentChapter.url != chapter.url) return;
      setState(() => _currentChapterBookmark = bookmark);
      triggerHapticTap();
      ToastUtils.showInfo('已加入书签', context: context);
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '切换阅读书签失败',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['reader_bookmark', 'toggle', 'failed'],
      );
      if (mounted) ToastUtils.showError('书签操作失败，请重试', context: context);
    }
  }

  /// 当前阅读位置的锚点：分页取当前页首，滚动取最近采样锚点
  ReadingAnchor? _currentPageAnchor() {
    final paged = _pageCtrl.currentAnchor(_currentChapter.url);
    if (paged != null) return paged;
    return _concat.lastReadingAnchor;
  }

  /// 仅收起胶囊菜单（保留选区高亮；想法气泡打开前用）
  void _closeSelectionMenu() {
    _selectionMenuHandle?.dismiss();
  }

  /// 正文点击（滚动模式）：有选区先清选区，否则切换沉浸态
  void _handleBodyTap() {
    if (_activeSelection != null) {
      _clearSelection();
      return;
    }
    _toggleChrome();
  }

  /// 分页三区点击/翻页入口共用：有选区先清选区
  bool _consumeSelectionBeforeAction() {
    if (_activeSelection == null) return false;
    _clearSelection();
    return true;
  }

  /// 刷新阅读上下文（保留书/章，重置划词引用；quote 非空时写入引用）
  void _refreshReadingContext({String? quote}) {
    final cur = ref.read(readingContextProvider);
    ref.read(readingContextProvider.notifier).state = ReadingContext(
      novelTitle: cur.novelTitle,
      chapterTitle: cur.chapterTitle,
      novelUrl: cur.novelUrl,
      chapterUrl: cur.chapterUrl,
      quote: quote,
    );
  }

  /// 点正文尾随标记 → 回看气泡（删除 / 问 AI / 按批注重写）
  void _showMarkReviewBubble(ReaderMark mark, Offset pos) {
    _clearSelection();
    _markBubbleClose?.call();
    _markBubbleClose = showMarkBubble(
      context: context,
      anchor: pos,
      mark: mark,
      onDelete: () async {
        final int? id = mark.id;
        try {
          if (id != null) {
            await ref.read(readerMarkRepositoryProvider).delete(id);
          }
        } catch (e, stackTrace) {
          LoggerService.instance.e(
            '删除划词标注失败: $e',
            stackTrace: stackTrace.toString(),
            category: LogCategory.database,
            tags: ['reader_mark', 'delete', 'failed'],
          );
          if (mounted) ToastUtils.showError('删除失败，请重试', context: context);
          return;
        }
        if (!mounted) return;
        setState(() {
          final list = _marksByChapter[mark.chapterUrl];
          if (list != null) {
            _marksByChapter[mark.chapterUrl] =
                list.where((m) => m.id != id).toList();
          }
        });
        ref.read(readerMarkSignalProvider(widget.novel.url).notifier).bump();
        triggerHapticTap();
        ToastUtils.showInfo('已删除', context: context);
      },
      onAskAI: (String quote) {
        _refreshReadingContext(quote: quote);
        showCompanionPanel(
          context,
          quote: quote,
          initialDraft: '关于「$quote」：',
        );
      },
      onRewrite: _startAnnotationRewrite,
    );
  }

  // ===================== 按标注重写（annotation_rewrite 场景会话）=====================

  /// 启动按标注重写：改写交给 annotation_rewrite 场景的 [ScenarioSession]，
  /// 过程（读章/替换/思考）通过对话窗口实时可见。
  ///
  /// 点击入口前：`_currentMarks.isNotEmpty` 由按钮构造条件保证；
  /// 运行中：不重复启动，点击转为重新打开对话窗口查看进度；
  /// 编辑模式下拒绝启动。
  /// 成功后清理本章节标注（已被 AI 消化，保留会误导「还有待重写标注」）。
  Future<void> _startAnnotationRewrite() async {
    if (_isRewriteRunning) {
      // 会话存在全局 scenarioSessionsProvider，启动时弹出的对话窗口被关掉后，
      // 点击 FAB 重开仍能看到正在跑的过程；静默 return 会让用户误以为按钮失灵。
      AgentChatLauncherEntry.open(context,
          scenarioId: ScenarioIds.annotationRewrite);
      return;
    }
    if (_currentMarks.isEmpty) return;
    final isEditMode = ref.read(readerEditModeProvider);
    if (isEditMode) {
      ToastUtils.showError('编辑模式下不可重写，请先退出编辑', context: context);
      return;
    }

    // 锁定章节在 widget.chapters 列表里的 1-based position。
    // 真实写库走 _currentChapter.url，与 position 无关（仅在 list_chapters
    // 返回结果里标注给 LLM 看）。list_chapters 走 DB getCachedNovelChapters
    // 按 chapterIndex ASC 排序，与 widget.chapters 在阅读页保持一致。
    final lockedPosition = _currentChapterIndex + 1;
    // marks → 现有标注重写链路的标注形状（selectedText 替代整段预览，
    // AI 拿到的定位更精准）；note 为空时退化为预览文本
    final int now = DateTime.now().millisecondsSinceEpoch;
    final annotations = [
      for (final m in _currentMarks)
        ParagraphAnnotation(
          novelUrl: widget.novel.url,
          chapterUrl: m.chapterUrl,
          paragraphIndex: m.paragraphIndex,
          paragraphPreview: m.selectedText,
          content: m.note.isEmpty ? m.selectedText : m.note,
          createdAt: m.createdAt,
          updatedAt: now,
        ),
    ];

    // 启动时快照改写目标章节：改写期间用户可原地切章（_currentChapter 被换掉），
    // 完成后的标注清理、内容 diff、banner 都必须对准这里记录的章节。
    _rewriteChapterUrl = _currentChapter.url;
    _rewriteChapterTitle = _currentChapter.title;

    setState(() => _isRewriteRunning = true);

    LoggerService.instance.i(
      '启动按标注重写: chapter=${_currentChapter.title} '
      'annotations=${annotations.length} position=$lockedPosition',
      category: LogCategory.ai,
      tags: ['reader', 'rewrite', 'start'],
    );

    try {
      // 打开对话窗口（切到 annotation_rewrite 场景），让用户实时看到 agent 工作过程
      AgentChatLauncherEntry.open(context,
          scenarioId: ScenarioIds.annotationRewrite);

      final session = ref
          .read(scenarioSessionsProvider.notifier)
          .get(ScenarioIds.annotationRewrite);
      final outcome = await session.startAnnotationRewrite(
        novelUrl: widget.novel.url,
        novelTitle: widget.novel.title,
        chapterUrl: _currentChapter.url,
        chapterTitle: _currentChapter.title,
        lockedPosition: lockedPosition,
        annotations: annotations,
      );

      if (!mounted) return;
      setState(() => _isRewriteRunning = false);

      if (outcome.success) {
        // 标注已被 AI 重写消化 → 清理（DB + 内存），对准启动时锁定的章节
        await _clearAnnotationsAfterRewrite();
        if (!mounted) return;
        // 用户改写期间可能已切到其它章节，提示语对准被改写的章节
        final stillViewing = _currentChapter.url == _rewriteChapterUrl;
        ToastUtils.showSuccess(
          stillViewing
              ? '已按标注重写本章（${outcome.updateCount} 处修改）'
              : '已按标注重写《$_rewriteChapterTitle》（${outcome.updateCount} 处修改）',
          context: context,
        );
        // 顶部 banner 只在用户仍停留在被改写章节时展示（banner 文案是"本章"），
        // 5s 后自动消失
        if (stillViewing) {
          _bannerTimer?.cancel();
          setState(() => _showRewriteBanner = true);
          _bannerTimer = Timer(const Duration(seconds: 5), () {
            if (mounted) setState(() => _showRewriteBanner = false);
          });
        }
      } else {
        ErrorHelper.showErrorWithLog(
          context,
          '按标注重写失败: ${outcome.error}',
          category: LogCategory.ai,
          tags: ['reader', 'rewrite', 'failed'],
        );
      }
    } catch (e, st) {
      LoggerService.instance.e(
        '按标注重写异常: $e',
        stackTrace: st.toString(),
        category: LogCategory.ai,
        tags: ['reader', 'rewrite', 'exception'],
      );
      if (!mounted) return;
      setState(() => _isRewriteRunning = false);
      ErrorHelper.showErrorWithLog(
        context,
        '按标注重写异常: $e',
        category: LogCategory.ai,
        tags: ['reader', 'rewrite', 'exception'],
      );
    }
  }

  /// 重写成功后清理本章节划词标注（DB + 内存状态）。
  /// 对准启动时锁定的 [_rewriteChapterUrl]——改写期间用户可能已原地切章，
  /// 实时 [_currentChapter] 已不可信。
  Future<void> _clearAnnotationsAfterRewrite() async {
    final chapterUrl = _rewriteChapterUrl ?? _currentChapter.url;
    try {
      await ref.read(readerMarkRepositoryProvider).deleteByChapter(chapterUrl);
    } catch (e, st) {
      // 删除失败：保留内存标注并提示，不假装已清理（DB 里仍存在）。
      LoggerService.instance.e(
        '清理章节划词标注失败: $e',
        stackTrace: st.toString(),
        category: LogCategory.ai,
        tags: ['reader', 'rewrite', 'clear_marks', 'failed'],
      );
      return;
    }
    if (mounted) setState(() => _marksByChapter.remove(chapterUrl));
    // 信号 family key 是 novelUrl（消费方 readerMarkCountByChapter 同键），
    // 之前误用 chapterUrl 导致作品页章节角标不刷新。
    ref.read(readerMarkSignalProvider(widget.novel.url).notifier).bump();
  }

  /// ref.listen 回调：agent 写库 → diff 新旧段落 → 登记待揭示段落
  ///
  /// 守卫：
  /// - 仅在改写运行期间消化内容更新；其它来源的变化（用户编辑保存/切章/刷新）
  ///   直接清空揭示状态。
  /// - 仅消化「正在展示被改写章节」的更新：用户切到其它章节后，全局内容状态
  ///   属于那个章节，与改写 diff 语义完全对不上，必须忽略（防跨章节污染）。
  ///
  /// 对齐策略：段落级公共前缀/后缀对齐。中段长度一致时逐段配对，变化段登记
  /// 揭示（含改写前文本占位）；中段有段落增删（合并/拆分）时索引整体错位，
  /// 丢弃中段及之后的登记、该区域瞬时替换——前缀区域已登记的揭示不受影响。
  void _onContentChangedForRewrite(
      ChapterContentState? prev, ChapterContentState next) {
    if (!_isRewriteRunning) {
      // 非 agent 期间的内容变化（用户编辑保存/切章/刷新）：清空揭示状态
      if (_pendingReveals.isNotEmpty || _pendingOldTexts.isNotEmpty) {
        _pendingReveals.clear();
        _pendingOldTexts.clear();
      }
      return;
    }
    if (prev == null || prev.content == next.content) return;
    if (next.currentChapter?.url != _rewriteChapterUrl) {
      // 阅读页已切到其它章节（或内容状态尚未挂上目标章节）：忽略，
      // 场景层此时也不会再写入内容状态（双保险）
      return;
    }

    // 段落拆分与显示层同源（ReaderChapterSegment.splitParagraphs）
    final oldParas = ReaderChapterSegment.splitParagraphs(prev.content);
    final newParas = ReaderChapterSegment.splitParagraphs(next.content);

    var prefix = 0;
    while (prefix < oldParas.length &&
        prefix < newParas.length &&
        oldParas[prefix] == newParas[prefix]) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < oldParas.length - prefix &&
        suffix < newParas.length - prefix &&
        oldParas[oldParas.length - 1 - suffix] ==
            newParas[newParas.length - 1 - suffix]) {
      suffix++;
    }
    final oldMidEnd = oldParas.length - suffix;
    final newMidEnd = newParas.length - suffix;

    var changed = 0;
    if (oldMidEnd - prefix == newMidEnd - prefix) {
      // 中段可逐段配对：变化段落登记揭示（允许已揭示段落再次动画）
      for (var i = prefix; i < newMidEnd; i++) {
        if (oldParas[i] == newParas[i]) continue;
        changed++;
        _pendingOldTexts[i] = oldParas[i];
        _pendingReveals[i] = newParas[i];
      }
    } else {
      // 中段段落增删（合并/拆分）：索引错位，登记失效 → 中段瞬时替换
      LoggerService.instance.d(
        '标注重写 中段段落数变化 (${oldParas.length} → ${newParas.length})，'
        '[$prefix, $newMidEnd) 区间回退瞬时替换',
        category: LogCategory.ai,
        tags: ['reader', 'rewrite', 'fallback_instant'],
      );
      _pendingReveals.removeWhere((i, _) => i >= prefix);
      _pendingOldTexts.removeWhere((i, _) => i >= prefix);
    }
    if (changed > 0 && mounted) {
      setState(() {}); // 触发显示层按 pending 重建（未揭示段落显示旧文本）
    }
    LoggerService.instance.d(
      '标注重写 内容变化: $changed 段待揭示 (pending=${_pendingReveals.length})',
      category: LogCategory.ai,
      tags: ['reader', 'rewrite', 'pending'],
    );
  }

  /// ParagraphWidget 打字机动画播完回调：撤销该段的揭示登记，
  /// 让段落静态显示新文本。**不匹配则保留登记**——动画期间 agent 又改了
  /// 这一段时，登记里已是最新文本，下一次构建会以新目标重启动画。
  /// 揭示登记只归属被改写章节（chapterUrl 仅用于确认），清理无需区分。
  void _onParagraphRevealComplete(
      String chapterUrl, int index, String revealedText) {
    if (_pendingReveals[index] != revealedText) return;
    _pendingReveals.remove(index);
    _pendingOldTexts.remove(index);
    if (mounted) setState(() {});
  }

  /// 改写模式 FAB 内容：auto_fix_high 图标 + 标注数量徽标 + 运行中转圈
  ///
  /// 由 [AgentFloatingShell] 通过 overrideChild 渲染（仅本章节有标注时）。
  /// 角标数量 = `_currentMarks.length`，让用户一眼看到有几条待消化批注。

  /// 顶部 banner：重写成功后短暂展示，可一键打开版本历史还原
  Widget _buildRewriteBanner(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: theme.colorScheme.primary.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.18),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            Icon(
              Icons.auto_fix_high,
              size: 18,
              color: theme.colorScheme.onPrimary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '本章已按标注重写',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              onPressed: () {
                _bannerTimer?.cancel();
                setState(() => _showRewriteBanner = false);
                _showVersionHistory();
              },
              style: TextButton.styleFrom(
                foregroundColor: theme.colorScheme.onPrimary,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('还原'),
            ),
          ],
        ),
      ),
    );
  }

  // 显示阅读设置面板（UI 2.0 Aa 面板：即改即见 + 按书记忆）
  void _applyDisplaySettingsChange(ReaderDisplaySettings next) {
    // 滚动 ↔ 分页切换：切换前捕获当前位置锚点，切完后在目标模式恢复。
    final bool wasPaged = _isPagedMode;
    final bool willPaged = next.pageMode != ReaderPageMode.scroll &&
        !ref.read(readerEditModeProvider);
    final bool modeChanged = wasPaged != willPaged;
    ReadingAnchor? modeAnchor;
    if (modeChanged) {
      if (wasPaged) {
        modeAnchor = _pageCtrl.currentAnchor(_currentChapter.url);
      } else {
        final a = _concat.lastReadingAnchor;
        if (a != null && a.chapterUrl == _currentChapter.url) {
          modeAnchor = a;
        }
      }
    }
    _systemChromeApplied = true;
    _applyReaderSystemChrome(next.background);
    if (willPaged) _concat.closeAnchorTracking();
    if (modeChanged && mounted) {
      if (willPaged) {
        setState(() {
          _pagedInitialAnchor = modeAnchor;
          _pagedAnchorEntryRestore = false;
          _pagedAnchorToastPending = false;
          _pagedSearchJumpPending = false;
        });
      } else {
        setState(() {
          _pendingScrollRestoreAnchor = modeAnchor;
        });
      }
    }
  }

  void _showReaderSettingsSheet() {
    final notifier = ref.read(readerSettingsStateNotifierProvider.notifier);
    showReaderSettingsSheet(
      context: context,
      settings: _effectiveDisplaySettings,
      hasNovelOverride: ref
              .read(readerSettingsStateNotifierProvider)
              .valueOrNull
              ?.hasNovelOverride(widget.novel.url) ??
          false,
      onChanged: (next) async {
        await notifier.setForNovel(widget.novel.url, next);
        _applyDisplaySettingsChange(next);
      },
      onReset: () async {
        final previous = _effectiveDisplaySettings;
        await notifier.resetNovel(widget.novel.url);
        final next = ref
                .read(readerSettingsStateNotifierProvider)
                .valueOrNull
                ?.effective(widget.novel.url) ??
            previous;
        _applyDisplaySettingsChange(next);
        if (mounted) {
          ToastUtils.showSuccess('已恢复默认排版', context: context);
        }
        return next;
      },
      onSaveAsDefault: () async {
        final previous = _effectiveDisplaySettings;
        await notifier.saveAsDefault(widget.novel.url);
        final next = ref
                .read(readerSettingsStateNotifierProvider)
                .valueOrNull
                ?.effective(widget.novel.url) ??
            previous;
        _applyDisplaySettingsChange(next);
        if (mounted) {
          ToastUtils.showSuccess('已设为默认 · 新书沿用这套设置', context: context);
        }
        return next;
      },
      // 滚动模式独有参数（Aa 面板「翻页」页签在滚动模式下展示）
      scrollSpeed: _scrollSpeed,
      textBrightness: _textBrightness,
      onScrollSpeedChanged: (v) async {
        await notifier.setScrollSpeed(v);
        if (shouldAutoScroll) startAutoScroll();
      },
      onTextBrightnessChanged: (v) => notifier.setTextBrightness(v),
    );
  }

  // ========== 辅助方法 ==========

  // 保存编辑后的章节内容

// ============ Content Editing ============
  Future<void> _saveEditedContent() async {
    final contentState = ref.read(chapterContentStateNotifierProvider);
    if (contentState.currentChapter?.url != _currentChapter.url) {
      ToastUtils.showError('章节已切换，请等待当前章节加载后再保存', context: context);
      return;
    }
    final content = _fullTextEditController.text;
    try {
      // 走 ChapterMutationNotifier 收口：写库 + bump signal 触发章节列表软刷新
      await ref.read(chapterMutationProvider.notifier).updateChapterContent(
            _currentChapter.url,
            content,
            source: 'edit',
            novelUrl: widget.novel.url,
          );

      if (mounted) {
        ToastUtils.showSuccess('章节内容已保存', context: context);
      }
    } catch (e, stackTrace) {
      if (!mounted) return;
      ErrorHelper.showErrorWithLog(
        context,
        '保存编辑内容失败',
        stackTrace: stackTrace,
        category: LogCategory.database,
        tags: ['save', 'chapter-content', 'edit'],
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // 监听设置状态变化（仅用于触发 rebuild；字段值通过 getter 实时读取）
    ref.watch(readerSettingsStateNotifierProvider);

    // 字体大小变化 → 全部内容重新排版，块高与起点偏移缓存整体失效。
    // 经拼接控制器显式失效（原实现在此直接改写 _knownBlockHeights 等
    // State 成员，现收敛为控制器方法，行为不变）。
    _concat.invalidateGeometryForFontSize(_fontSize);

    // 使用 ref.watch 监听编辑模式状态
    final isEditMode = ref.watch(readerEditModeProvider);

    // ⭐ 关键修复：监听章节内容状态，确保内容加载后UI重建（修复空白页面问题）
    final contentState = ref.watch(chapterContentStateNotifierProvider);

    // UI 2.0 显示设置（per-novel ⊕ 全局；加载未完成回落内置默认）
    final settingsAsync = ref.watch(readerSettingsStateNotifierProvider);
    final ReaderDisplaySettings displaySettings =
        settingsAsync.valueOrNull?.effective(widget.novel.url) ??
            const ReaderDisplaySettings();
    ref.listen(readerSettingsStateNotifierProvider, (previous, next) {
      final settings = next.valueOrNull?.effective(widget.novel.url);
      if (settings != null && mounted) {
        _applyReaderSystemChrome(settings.background);
      }
    });
    final bool isPaged =
        !isEditMode && displaySettings.pageMode != ReaderPageMode.scroll;
    _isPagedMode = isPaged;
    // 阅读背景决定状态栏图标明暗；分页与滚动模式共用同一入口。
    if (!_systemChromeApplied) {
      _systemChromeApplied = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _applyReaderSystemChrome(displaySettings.background);
      });
    }

    // 监听内容变化 → agent 写库时 diff 段落并登记待揭示
    ref.listen<ChapterContentState>(
      chapterContentStateNotifierProvider,
      _onContentChangedForRewrite,
    );

    // 全局内容状态 → 章节块同步（导航装载 / 刷新 / 编辑保存 / 改写落库）。
    // ⚠️ 时序约束：必须保留在 build 内、_buildSegments 之前**同步**执行，
    // 不能改成 ref.listen 回调——loadChapter 的装载序列是「setCurrentContext
    // → setLoading(true) → clearContent → 抓取 → setContent →
    // setLoading(false)」多次离散赋值，Riverpod 监听器会在每次赋值时同步
    // 触发，会观察到「新章节上下文 + 旧章节内容」的中间态（setCurrentContext
    // 已写入、clearContent 尚未执行），把旧内容错建成新章节的块；而 build
    // 只在状态“落定”后的帧边界执行（要么 isLoading=true、要么内容已与当前章
    // 一致），天然规避中间态。每帧重复调用幂等。块变更经拼接控制器的显式
    // 方法完成（不再直接改写 State 成员）。
    // UI 2.0：分页模式绕过拼接引擎（不走 concat/几何缓存）。
    if (!isPaged) {
      _concat.syncCurrentBlockFrom(contentState);
      // 分页→滚动切换 / 目录跨章书签跳转的待恢复锚点：等拼接块本帧布局后恢复
      final pendingAnchor = _pendingScrollRestoreAnchor;
      if (pendingAnchor != null) {
        _pendingScrollRestoreAnchor = null;
        unawaited(_restoreScrollAnchorDeferred(pendingAnchor));
      }
    }

    // 正文分段：阅读模式 = 全部已拼接章节；编辑模式 = 仅当前章（分页模式不需要）
    final segments =
        isPaged ? const <ReaderChapterSegment>[] : _buildSegments(isEditMode);

    // 本章番外角标数据：按宿主小说分桶的章 → 番外数映射（番外创建/删除后
    // sideStorySignalProvider bump 自动重查）。用动态 [_currentChapter.url]
    // 取数，无限滚动跨章时角标跟随。
    final sideStoryCountsAsync =
        ref.watch(sideStoryCountsProvider(widget.novel.url));
    _sideStoryCounts = sideStoryCountsAsync.valueOrNull ?? const {};

    // 分页系统栏配色已在 build 头部应用；这里按模式装配主体与 FAB。
    return PopScope(
      canPop: !isEditMode,
      onPopInvokedWithResult: (didPop, result) async {
        if (!didPop && isEditMode) {
          await _saveEditedContent();
          if (mounted) {
            ref.read(readerEditModeProvider.notifier).setEnabled(false);
          }
        }
      },
      child: Scaffold(
        // 顶栏不用 Scaffold.appBar 而以悬浮覆盖层呈现（见 _buildBody）：
        // Scaffold.appBar 显隐会推挤 body 导致正文抖动，覆盖层不动正文布局
        // UI 2.0 分页模式：阅读背景独立于 App 主题，Scaffold 底色随背景
        backgroundColor: isPaged ? displaySettings.background.bgColor : null,
        body: _buildBody(
          context,
          isEditMode,
          segments,
          contentState,
          displaySettings: displaySettings,
          isPaged: isPaged,
        ),
        // 自动滚动按钮：仅滚动模式显示（UI 2.0 里自动滚动并入滚动模式）
        floatingActionButton: isPaged
            ? null
            : (contentState.content.isEmpty || !_isChromeVisible)
                ? null
                : ReaderActionButtons(
                    isAutoScrolling: isAutoScrolling, // Mixin getter
                    isAutoScrollPaused: isAutoScrollPaused, // Mixin getter
                    onToggleAutoScroll: toggleAutoScroll, // Mixin method
                  ),
      ),
    );
  }

  /// 顶部工具栏覆盖层总高（状态栏 + 工具栏），banner 等提示在
  /// 工具栏可见时需避让到其下方
  double get _toolbarOverlayHeight =>
      MediaQuery.paddingOf(context).top + kToolbarHeight;

  /// 构建阅读器主体内容。
  ///
  /// 正文（含加载/错误态）永远全屏铺满；工具栏/底栏为悬浮覆盖层，
  /// 显隐只做淡入淡出——正文布局不随沉浸切换移动（修复抖动）。
  /// UI 2.0：分页模式走 [_buildPagedBody]（独立 chrome 配色与交互）。
  Widget _buildBody(
    BuildContext context,
    bool isEditMode,
    List<ReaderChapterSegment> segments,
    ChapterContentState contentState, {
    required ReaderDisplaySettings displaySettings,
    required bool isPaged,
  }) {
    return AnimatedSwitcher(
      duration: AppMotion.layer,
      switchInCurve: AppMotion.layerEmphasized,
      switchOutCurve: AppMotion.emphasized,
      child: KeyedSubtree(
        key: ValueKey(isPaged ? 'paged-reader' : 'scroll-reader'),
        child: _buildModeBody(
          context,
          isEditMode,
          segments,
          contentState,
          displaySettings: displaySettings,
          isPaged: isPaged,
        ),
      ),
    );
  }

  Widget _buildModeBody(
    BuildContext context,
    bool isEditMode,
    List<ReaderChapterSegment> segments,
    ChapterContentState contentState, {
    required ReaderDisplaySettings displaySettings,
    required bool isPaged,
  }) {
    if (isPaged) {
      return _buildPagedBody(
        context,
        contentState,
        displaySettings,
        forceLoading: !ref.watch(readerSettingsStateNotifierProvider).hasValue,
      );
    }
    // 有划词标注时菜单展示「按标注重写」（替代旧改写悬浮球）
    final bool hasAnnotations = _currentMarks.isNotEmpty;
    final bool settingsReady =
        ref.watch(readerSettingsStateNotifierProvider).hasValue;
    final bool currentContentReady =
        contentState.currentChapter?.url == _currentChapter.url;
    Widget content;
    if (!settingsReady || !currentContentReady || contentState.isLoading) {
      content = const Center(child: CircularProgressIndicator());
    } else if (contentState.errorMessage.isNotEmpty) {
      content = ReaderErrorView(
        errorMessage: contentState.errorMessage,
        onRetry: () => _loadChapterContent(resetScrollPosition: false),
      );
    } else if (contentState.content.trim().isEmpty) {
      // 检查内容是否为空（修复空白页面问题）
      content = ReaderErrorView(
        errorMessage: '章节内容为空，请尝试刷新或联系开发者',
        onRetry: () => _loadChapterContent(
          resetScrollPosition: false,
          forceRefresh: true,
        ),
      );
    } else {
      // 主要内容区域（点击正文切换沉浸模式；段落级延迟揭示见 ReaderContentView）
      content = GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _handleBodyTap,
        child: ReaderContentView(
          segments: segments,
          blockStartKeys: _concat.blockStartKeys,
          fontSize: _fontSize,
          textBrightness: _textBrightness,
          isEditMode: isEditMode,
          isAutoScrolling: isAutoScrolling,
          onSentenceLongPress: (chapterUrl, paragraphIndex, paragraph,
                  charOffset, globalPos) =>
              _handleSentenceLongPress(
                  chapterUrl, paragraphIndex, paragraph, charOffset, globalPos),
          selectionProvider: (chapterUrl, paragraphIndex) {
            final sel = _activeSelection;
            if (sel == null ||
                sel.chapterUrl != chapterUrl ||
                sel.paragraphIndex != paragraphIndex) {
              return null;
            }
            return (start: sel.start, end: sel.end);
          },
          selectionColor: const Color(0x4DB8843A), // 纸色背景的 r-sel 琥珀
          marksByChapter: _marksByChapter,
          markHighlightColor: const Color(0x38B8843A), // 纸色 r-hl
          onMarkTap: (chapterUrl, mark, pos) =>
              _showMarkReviewBubble(mark, pos),
          onParagraphRevealComplete: _onParagraphRevealComplete,
          onContentChanged: (index, newContent) {
            // 仅支持全文编辑模式（index=-1）
            assert(index == -1, '只支持全文编辑模式，段落编辑模式已废弃');
            // 使用 addPostFrameCallback 避免在构建阶段调用 setState
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              setState(() {
                _contentController.setContent(newContent);
              });
            });
          },
          scrollController: _scrollController,
          fullTextController: _fullTextEditController,
          onPointerDown: () {
            // 手指接触屏幕，暂停自动滚动
            if (isAutoScrolling) {
              handleTouch();
            }
          },
          onPointerUp: () {
            // handleTouch() 已经设置了恢复定时器，所以这里不需要额外处理
          },
        ),
      );
    }

    final currentIndex = _currentChapterIndex;
    final hasPrevious = currentIndex > 0;
    final hasNext =
        currentIndex != -1 && currentIndex < widget.chapters.length - 1;

    // 工具栏可见时，顶部提示避让到工具栏下方
    final topTipOffset = _isChromeVisible ? _toolbarOverlayHeight + 8 : 8.0;
    // 底部提示避让到底栏（底栏含安全区）上方
    final bottomTipOffset =
        _isChromeVisible ? MediaQuery.paddingOf(context).bottom + 88 : 88.0;

    return Stack(
      children: [
        content,
        // 滚动模式细进度线：贴底、不接收手势，沉浸时让出完整内容宽度。
        if (!contentState.isLoading &&
            contentState.errorMessage.isEmpty &&
            segments.isNotEmpty)
          Positioned(
            left: 0,
            right: 0,
            top: MediaQuery.paddingOf(context).top +
                (_isChromeVisible ? kToolbarHeight : 0) +
                2,
            child: ReaderScrollProgress(
              controller: _scrollController,
              color: context.appColors.accent2,
              trackColor:
                  _effectiveDisplaySettings.background.inkDimColor.withValues(
                alpha: 0.28,
              ),
            ),
          ),
        // 顶部「已按标注重写」banner（重写成功后短暂展示，可一键还原）
        if (_showRewriteBanner)
          Positioned(
            top: topTipOffset,
            left: 16,
            right: 16,
            child: _buildRewriteBanner(context),
          ),
        // 拼接失败重试入口（上一章：顶部；下一章：底栏上方）
        if (_concat.prevConcatFailed)
          Positioned(
            top: topTipOffset,
            left: 16,
            right: 16,
            child: Center(
              child: _buildConcatRetryChip('上一章加载失败，点击重试', () {
                setState(() => _concat.clearPrevConcatFailure());
                _concat.prependPreviousChapter(force: true);
              }),
            ),
          ),
        if (_concat.concatDirection == ReaderConcatDirection.next)
          Positioned(
            bottom: bottomTipOffset,
            left: 0,
            right: 0,
            child: Center(child: _buildConcatStatusChip('正在加载下一章…')),
          ),
        if (_concat.nextConcatFailed)
          Positioned(
            bottom: bottomTipOffset,
            left: 16,
            right: 16,
            child: Center(
              child: _buildConcatRetryChip('下一章加载失败，点击重试', () {
                setState(() => _concat.clearNextConcatFailure());
                _concat.appendNextChapter(force: true);
              }),
            ),
          ),
        // 底部章节切换栏（滚动模式沿用旧版「上一章 / N / 下一章」条）
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: IgnorePointer(
            ignoring: !_isChromeVisible,
            child: AnimatedOpacity(
              opacity: _isChromeVisible ? 1.0 : 0.0,
              duration: _chromeFadeDuration,
              child: Container(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  boxShadow: [
                    BoxShadow(
                      color:
                          Theme.of(context).shadowColor.withValues(alpha: 0.1),
                      blurRadius: 4,
                      offset: const Offset(0, -2),
                    ),
                  ],
                ),
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16.0, vertical: 8.0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        ElevatedButton.icon(
                          onPressed: hasPrevious ? _goToPreviousChapter : null,
                          icon: const Icon(Icons.arrow_back),
                          label: const Text('上一章'),
                        ),
                        Text(
                          '${currentIndex + 1}/${widget.chapters.length}',
                          style: const TextStyle(fontSize: 14),
                        ),
                        ElevatedButton.icon(
                          onPressed: hasNext ? _goToNextChapter : null,
                          icon: const Icon(Icons.arrow_forward),
                          label: const Text('下一章'),
                          style: ElevatedButton.styleFrom(
                            iconAlignment: IconAlignment.end,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // 顶部工具栏（悬浮覆盖层：正文铺到状态栏后面，工具栏覆盖其上，
        // 显隐不再推挤正文；加载/错误态同样覆盖，保证始终有返回入口）
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            ignoring: !_isChromeVisible,
            child: AnimatedOpacity(
              opacity: _isChromeVisible ? 1.0 : 0.0,
              duration: _chromeFadeDuration,
              child: ReaderAppBar(
                novel: widget.novel,
                currentChapter: _currentChapter,
                chapters: widget.chapters,
                isEditMode: isEditMode,
                showAnnotationRewrite: hasAnnotations,
                sideStoryCount: _sideStoryCounts[_currentChapter.url] ?? 0,
                onSideStoryTap: _openSideStoryList,
                onToggleEditMode: () =>
                    ref.read(readerEditModeProvider.notifier).toggle(),
                onSaveAndExitEditMode: () async {
                  await _saveEditedContent();
                  ref.read(readerEditModeProvider.notifier).toggle();
                },
                onMenuAction: _handleMenuAction,
              ),
            ),
          ),
        ),
        // 滚动模式同样挂载伴读面板；否则菜单入口只改状态、页面无任何反馈。
        Positioned.fill(
          child: ReaderCompanionPanel(
            visible: _companionVisible,
            height: _companionHeight,
            initialDraft: _companionDraft,
            onClose: _closeCompanionChat,
          ),
        ),
      ],
    );
  }

  // ========== UI 2.0 分页模式 ==========

  /// 分页正文段落（当前章内容 → 段落列表；加载/错误态由外层分支处理）
  List<String> _pagedParagraphs(ChapterContentState contentState) =>
      contentState.content.isEmpty
          ? const <String>[]
          : ReaderChapterSegment.splitParagraphs(contentState.content);

  /// 分页模式主体：分页表面 + 顶/底栏覆盖层 + 沉浸态伴读胶囊。
  /// 配色全部取自阅读背景（独立于 App 主题）。
  Widget _buildPagedBody(
    BuildContext context,
    ChapterContentState contentState,
    ReaderDisplaySettings settings, {
    bool forceLoading = false,
  }) {
    final ReaderBackground palette = settings.background;
    final int currentIndex =
        _currentChapterIndex < 0 ? 0 : _currentChapterIndex;
    final bool effectiveLoading = forceLoading ||
        contentState.isLoading ||
        contentState.currentChapter?.url != _currentChapter.url;

    final bool hasContent =
        !effectiveLoading && contentState.content.trim().isNotEmpty;
    if (hasContent &&
        (_pagedRenderedChapterKey != _currentChapter.url ||
            !identical(_pagedRenderedContent, contentState.content))) {
      _pagedRenderedChapterKey = _currentChapter.url;
      _pagedRenderedContent = contentState.content;
      _pagedRenderedParagraphs = _pagedParagraphs(contentState);
      _pagedRenderedChapterIndex = currentIndex;
    }
    final bool preserveOldPage = effectiveLoading &&
        _pagedRenderedChapterKey != null &&
        _pagedRenderedParagraphs.isNotEmpty;
    final String pageChapterKey =
        preserveOldPage ? _pagedRenderedChapterKey! : _currentChapter.url;
    final List<String> pageParagraphs = preserveOldPage
        ? _pagedRenderedParagraphs
        : _pagedParagraphs(contentState);
    final int pageChapterIndex =
        preserveOldPage ? _pagedRenderedChapterIndex : currentIndex;

    final Widget? page = preserveOldPage || hasContent
        ? _buildPagedPage(
            contentState: contentState,
            settings: settings,
            palette: palette,
            pageChapterKey: pageChapterKey,
            pageParagraphs: pageParagraphs,
            pageChapterIndex: pageChapterIndex,
          )
        : null;
    final Widget content = ReaderPagedContent(
      isLoading: effectiveLoading,
      hasContent: hasContent,
      errorMessage: contentState.errorMessage,
      palette: palette,
      page: page,
      onRetry: () => _loadChapterContent(resetScrollPosition: false),
      onForceRefresh: () =>
          _loadChapterContent(resetScrollPosition: false, forceRefresh: true),
    );

    // 工具栏可见时顶部提示避让（与滚动模式同款逻辑）
    final double topTipOffset =
        _isChromeVisible ? MediaQuery.paddingOf(context).top + 60 : 8.0;

    return PopScope(
      canPop: !_companionVisible,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _companionVisible) _closeCompanionChat();
      },
      child: Stack(
        children: [
          Positioned.fill(child: content),
          // 「已按标注重写」banner（重写成功提示，与滚动模式同款）
          if (_showRewriteBanner)
            Positioned(
              top: topTipOffset,
              left: 16,
              right: 16,
              child: _buildRewriteBanner(context),
            ),
          // 沉浸态「伴读」胶囊（替代旧 AI 悬浮球在阅读器内的职责）
          if (!_isChromeVisible && !contentState.isLoading)
            Positioned(
              bottom: MediaQuery.paddingOf(context).bottom + 10,
              left: 0,
              right: 0,
              child: ReaderCompanionPeek(
                palette: palette,
                onTap: _openCompanionChat,
              ),
            ),
          // 底栏覆盖层（滑杆 + 目录/日夜/Aa/伴读）
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              ignoring: !_isChromeVisible,
              child: AnimatedOpacity(
                opacity: _isChromeVisible ? 1.0 : 0.0,
                duration: _chromeFadeDuration,
                child: ReaderBottomBar(
                  currentIndex: currentIndex,
                  totalChapters: widget.chapters.length,
                  palette: palette,
                  onChapterSelected: (int index) {
                    if (index != _currentChapterIndex &&
                        index >= 0 &&
                        index < widget.chapters.length) {
                      _navigateToChapter(widget.chapters[index]);
                    }
                  },
                  onToc: () => _openToc(settings),
                  isBookmarked: _currentChapterBookmark?.chapterUrl ==
                      _currentChapter.url,
                  onBookmark: _toggleBookmark,
                  onToggleNight: _toggleReaderNight,
                  isDarkBackground: palette.isDark,
                  onSettings: _showReaderSettingsSheet,
                  onCompanion: _openCompanionChat,
                ),
              ),
            ),
          ),
          // 顶栏覆盖层（返回 / 章名 / 更多）
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_isChromeVisible,
              child: AnimatedOpacity(
                opacity: _isChromeVisible ? 1.0 : 0.0,
                duration: _chromeFadeDuration,
                child: ReaderTopBar(
                  palette: palette,
                  chapterTitle: _currentChapter.title,
                  bookTitle: widget.novel.title,
                  chapterPercent: _pagedChapterPercent,
                  onBack: () => Navigator.of(context).maybePop(),
                  onMore: _showReaderMenu,
                ),
              ),
            ),
          ),
          // 伴读面板：嵌入当前路由的 Stack，退场动画由独立容器保留。
          Positioned.fill(
            child: ReaderCompanionPanel(
              visible: _companionVisible,
              height: _companionHeight,
              initialDraft: _companionDraft,
              onClose: _closeCompanionChat,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPagedPage({
    required ChapterContentState contentState,
    required ReaderDisplaySettings settings,
    required ReaderBackground palette,
    required String pageChapterKey,
    required List<String> pageParagraphs,
    required int pageChapterIndex,
  }) {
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
      initialAnchor: _pagedInitialAnchor,
      onInitialAnchorApplied: _onPagedInitialAnchorApplied,
      onPagesReady: (pageCount) {
        if (pageChapterKey != _currentChapter.url || contentState.isLoading) {
          return;
        }
        // 搜索命中定位（优先于旧锚点/书签）：只消费一次
        if (_pagedSearchJumpPending &&
            widget.searchResult != null &&
            widget.searchResult!.chapterUrl == pageChapterKey) {
          _pagedSearchJumpPending = false;
          _jumpToSearchMatchPaged(widget.searchResult!, contentState.content);
          return;
        }
        // 书签·笔记列表跳转：切章排版完成后定位到含锚点的页
        if (_pendingAnchorJump != null) {
          final anchor = ReadingAnchor(
            chapterUrl: pageChapterKey,
            paragraphIndex: _pendingAnchorJump!.paragraphIndex,
            paragraphRatio: _pendingAnchorJump!.ratio,
          );
          _pendingAnchorJump = null;
          _pageCtrl.jumpToAnchor(anchor, pageChapterKey);
          return;
        }
        // 回退切章：落在本章最后一页
        if (_pagedJumpLastOnReady) {
          _pagedJumpLastOnReady = false;
          _pageCtrl.jumpToPage(pageCount - 1);
        }
      },
      onPageSettled: (page) {
        if (pageChapterKey == _currentChapter.url) _onPagedPageSettled(page);
      },
      onCenterTap: () {
        // 有划词选区时第一次点击 = 清选区（设计稿：不触发呼出菜单）
        if (_consumeSelectionBeforeAction()) return;
        _toggleChrome();
      },
      onRequestNextChapter: () {
        if (_consumeSelectionBeforeAction()) return;
        _goToNextChapter();
      },
      onRequestPreviousChapter: () async {
        if (_consumeSelectionBeforeAction()) return;
        final int index = _currentChapterIndex;
        if (index > 0) {
          await _navigateToChapter(
            widget.chapters[index - 1],
            jumpToLastPage: true,
          );
        } else {
          ToastUtils.showInfo('已经是第一章了', context: context);
        }
      },
      onSentenceLongPress:
          (int paragraphIndex, int charOffset, Offset globalPos) {
        if (paragraphIndex < 0 || paragraphIndex >= pageParagraphs.length) {
          return;
        }
        _handleSentenceLongPress(pageChapterKey, paragraphIndex,
            pageParagraphs[paragraphIndex], charOffset, globalPos);
      },
      activeSelection: _activeSelection == null ||
              _activeSelection!.chapterUrl != pageChapterKey
          ? null
          : (
              paragraphIndex: _activeSelection!.paragraphIndex,
              start: _activeSelection!.start,
              end: _activeSelection!.end,
            ),
      selectionColor: palette.selectionColor,
      marksByChapter: _marksForChapter(pageChapterKey),
      markHighlightColor: palette.highlightColor,
      onMarkTap: (mark, pos) => _showMarkReviewBubble(mark, pos),
      chapterIndex: pageChapterIndex,
      totalChapters: widget.chapters.length,
      controller: _pageCtrl,
    );
  }

  /// 全书阅读百分比（章序 + 章内页比例），顶栏与进度线共用口径
  int get _pagedChapterPercent {
    final int index = _currentChapterIndex < 0 ? 0 : _currentChapterIndex;
    final int total = widget.chapters.length;
    if (total <= 1) return 100;
    final int pageCount = _pageCtrl.pageCount;
    final double inChapter = pageCount <= 0
        ? 0
        : (_pagedDisplayedPage.clamp(0, pageCount - 1) + 1) / pageCount;
    return (((index + inChapter) / total) * 100).round().clamp(0, 100);
  }

  /// 页面落定：入场恢复提示 + 锚点/章节进度落库
  void _onPagedPageSettled(int page) {
    final chapterUrl = _currentChapter.url;
    setState(() => _pagedDisplayedPage = page);
    if (_hasPagedSettled &&
        _lastPagedSettledChapter == chapterUrl &&
        _lastPagedSettledPage != page) {
      triggerHapticTap();
    }
    _hasPagedSettled = true;
    _lastPagedSettledChapter = chapterUrl;
    _lastPagedSettledPage = page;
    // 翻页落定 → 清划词选区（设计稿：翻页/切章先 clearSel）
    if (_activeSelection != null) _clearSelection();
    if (_pagedAnchorToastPending) {
      _pagedAnchorToastPending = false;
      ToastUtils.showInfo('已回到上次阅读位置', context: context);
    }
    // 节流落库：快速连续翻页只写最后稳定页（deactivate 时兜底立即落库）
    _pagedPersistTimer?.cancel();
    _pagedPersistTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      _persistPagedProgress();
    });
  }

  /// 写当前分页锚点与章节进度（节流定时器 / deactivate 兜底共用）
  void _persistPagedProgress() {
    // 切章加载期间保留的是上一章页面，不能把旧页坐标写入新章。
    if (_pagedRenderedChapterKey != _currentChapter.url) return;
    final anchor = _pageCtrl.currentAnchor(_currentChapter.url);
    if (anchor != null) {
      unawaited(ref
          .read(novelRepositoryProvider)
          .updateLastReadAnchor(widget.novel.url, anchor));
    }
    final int index = _currentChapterIndex;
    if (index >= 0) {
      unawaited(ref
          .read(bookshelfMutationProvider.notifier)
          .updateReadProgress(widget.novel.url, index));
    }
  }

  /// 目录抽屉 → 跳章
  Future<void> _openToc(ReaderDisplaySettings settings) async {
    _clearSelection();
    final int index = _currentChapterIndex < 0 ? 0 : _currentChapterIndex;
    // 抽屉打开前查全本书签/标注（书签·笔记页签数据源）
    List<ReaderMark> marks = const [];
    List<ReaderBookmark> bookmarks = const [];
    try {
      marks = await ref
          .read(readerMarkRepositoryProvider)
          .getForNovel(widget.novel.url);
      bookmarks = await ref
          .read(readerBookmarkRepositoryProvider)
          .getForNovel(widget.novel.url);
    } catch (e, stackTrace) {
      LoggerService.instance.w(
        '书签·笔记列表加载失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['reader_mark', 'load', 'failed'],
      );
    }
    if (!mounted) return;

    final TocJump? jump = await showReaderTocDrawer(
      context: context,
      palette: settings.background,
      chapters: widget.chapters,
      currentIndex: index,
      marks: marks,
      bookmarks: bookmarks,
      onDeleteMark: (mark) async {
        final id = mark.id;
        if (id == null) return;
        try {
          await ref.read(readerMarkRepositoryProvider).delete(id);
        } catch (e, stackTrace) {
          LoggerService.instance.e(
            '删除划词标注失败: $e',
            stackTrace: stackTrace.toString(),
            category: LogCategory.database,
            tags: ['reader_mark', 'delete', 'failed'],
          );
          if (mounted) ToastUtils.showError('删除失败，请重试', context: context);
          return;
        }
        if (!mounted) return;
        setState(() {
          final list = _marksByChapter[mark.chapterUrl];
          if (list != null) {
            _marksByChapter[mark.chapterUrl] =
                list.where((m) => m.id != id).toList();
          }
        });
        ref.read(readerMarkSignalProvider(widget.novel.url).notifier).bump();
        triggerHapticTap();
      },
      onDeleteBookmark: (bookmark) async {
        try {
          await ref
              .read(readerBookmarkRepositoryProvider)
              .deleteForChapter(widget.novel.url, bookmark.chapterUrl);
        } catch (e, stackTrace) {
          LoggerService.instance.e(
            '删除阅读书签失败: $e',
            stackTrace: stackTrace.toString(),
            category: LogCategory.database,
            tags: ['reader_bookmark', 'delete', 'failed'],
          );
          if (mounted) ToastUtils.showError('删除失败，请重试', context: context);
          return;
        }
        if (!mounted) return;
        if (_currentChapterBookmark?.chapterUrl == bookmark.chapterUrl) {
          setState(() => _currentChapterBookmark = null);
        }
      },
    );
    if (!mounted || jump == null) return;

    // 章节可能已删除/重排：按 chapterUrl 反查当前索引并做越界保护
    // （此前直接用持久化 chapterIndex，旧 index 会跳错章甚至 RangeError）。
    int targetIndex = jump.chapterIndex;
    final String? jumpUrl = jump.chapterUrl;
    if (jumpUrl != null) {
      final i = widget.chapters.indexWhere((c) => c.url == jumpUrl);
      if (i >= 0) targetIndex = i;
    }
    if (targetIndex < 0 || targetIndex >= widget.chapters.length) {
      ToastUtils.showInfo('该章节已不存在', context: context);
      return;
    }
    final Chapter targetChapter = widget.chapters[targetIndex];
    final bool sameChapter = targetChapter.url == _currentChapter.url;
    final int? paraIndex = jump.paragraphIndex;
    if (paraIndex != null) {
      final anchor = ReadingAnchor(
        chapterUrl: targetChapter.url,
        paragraphIndex: paraIndex,
        paragraphRatio: jump.ratio ?? 0,
      );
      if (_isPagedMode) {
        if (sameChapter) {
          _pageCtrl.jumpToAnchor(anchor, _currentChapter.url);
        } else {
          await _navigateToChapter(
            targetChapter,
            anchorJump: (
              paragraphIndex: paraIndex,
              ratio: jump.ratio ?? 0,
            ),
          );
        }
      } else {
        // 滚动模式复用同一 ReadingAnchor 定位（此前只跳章/同章无反应）
        if (sameChapter) {
          unawaited(_restoreScrollAnchorDeferred(anchor));
        } else {
          _pendingAnchorJump = null;
          await _navigateToChapter(targetChapter);
          if (mounted && anchor.chapterUrl == _currentChapter.url) {
            setState(() => _pendingScrollRestoreAnchor = anchor);
          }
        }
      }
      return;
    }
    if (!sameChapter) {
      _pendingAnchorJump = null;
      await _navigateToChapter(targetChapter);
    }
  }

  /// 日/夜切换：深色背景 → 纸白；浅色背景 → 夜间（P1 固定夜间为夜色，
  /// 「记住上次夜色」随后续打磨）
  Future<void> _toggleReaderNight() async {
    final ReaderDisplaySettings current = _effectiveDisplaySettings;
    final ReaderBackground next = current.background.isDark
        ? ReaderBackground.paper
        : ReaderBackground.night;
    await ref
        .read(readerSettingsStateNotifierProvider.notifier)
        .setForNovel(widget.novel.url, current.copyWith(background: next));
    _systemChromeApplied = true;
    _applyReaderSystemChrome(next);
    triggerHapticTap();
  }

  /// 伴读入口：半屏面板嵌入阅读器 Stack，上方正文保持可交互（UI 2.0 P4）。
  void _openCompanionChat({String? quote, String? initialDraft}) {
    _refreshReadingContext(quote: quote);
    setState(() {
      _companionDraft = initialDraft;
      _companionHeight.value = 0.56;
      _companionVisible = true;
    });
  }

  void _closeCompanionChat() {
    if (!_companionVisible) return;
    setState(() => _companionVisible = false);
    _refreshReadingContext();
  }

  /// 分页模式「更多」菜单（与顶栏菜单同源动作；按标注重写按条件展示）
  void _showReaderMenu() {
    final bool hasAnnotations = _currentMarks.isNotEmpty;
    showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        MediaQuery.sizeOf(context).width - 16,
        MediaQuery.paddingOf(context).top + 56,
        16,
        0,
      ),
      color: context.appColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      items: [
        _menuItem('refresh', Icons.refresh, '刷新章节'),
        _menuItem('version_history', Icons.history, '版本历史'),
        _menuItem('create_snapshot', Icons.camera_alt_outlined, '创建快照'),
        _menuItem('side_story', Icons.auto_stories, '本章番外'),
        if (hasAnnotations)
          _menuItem('annotation_rewrite', Icons.auto_fix_high, '按标注重写'),
        _menuItem('edit_mode', Icons.edit_outlined, '编辑模式（转到滚动）'),
        _menuItem('reader_settings', Icons.tune, '阅读设置'),
      ],
    ).then((String? action) {
      if (!mounted || action == null) return;
      switch (action) {
        case 'refresh':
          _refreshChapter();
        case 'version_history':
          _showVersionHistory();
        case 'create_snapshot':
          _createSnapshot();
        case 'side_story':
          _openSideStoryList();
        case 'annotation_rewrite':
          _startAnnotationRewrite();
        case 'edit_mode':
          // 全文编辑依赖滚动列表：先切滚动模式再进入编辑
          ref
              .read(readerSettingsStateNotifierProvider.notifier)
              .setForNovel(
                  widget.novel.url,
                  _effectiveDisplaySettings.copyWith(
                      pageMode: ReaderPageMode.scroll))
              .then((_) {
            if (mounted) {
              ref.read(readerEditModeProvider.notifier).toggle();
            }
          });
        case 'reader_settings':
          _showReaderSettingsSheet();
      }
    });
  }

  PopupMenuItem<String> _menuItem(String value, IconData icon, String label) {
    return PopupMenuItem<String>(
      value: value,
      child: Row(
        children: [
          Icon(icon, size: 18, color: context.appColors.ink2),
          const SizedBox(width: 12),
          Text(label, style: TextStyle(color: context.appColors.ink)),
        ],
      ),
    );
  }

  // ========== 沉浸模式（点击正文隐藏/显示阅读 UI） ==========

  void _showChrome() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (!_isChromeVisible) {
      setState(() => _isChromeVisible = true);
    }
    // 唤出工具栏 = 用户要操作菜单：取消触摸暂停的 1 秒自动恢复，
    // 自动滚动保持暂停，直到隐藏工具栏或按 FAB 显式控制
    pauseAutoScrollUntilResumed();
  }

  void _hideChrome() {
    // immersiveSticky：隐藏状态栏/导航栏，从屏幕边缘滑入时临时显示后自动隐藏
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (_isChromeVisible) {
      setState(() => _isChromeVisible = false);
    }
    // 回到沉浸阅读：若此前有自动滚动意图（如唤菜单前在滚动）则接续滚动
    resumeAutoScrollIfIntended();
  }

  void _toggleChrome() {
    // 编辑模式需要工具栏与键盘布局，不进入沉浸
    if (ref.read(readerEditModeProvider)) return;
    if (_isChromeVisible) {
      _hideChrome();
    } else {
      _showChrome();
    }
  }

  // ========== 章内阅读位置锚点（重开恢复入口） ==========
  // 锚点的滚动采样、节流落库与恢复跳转执行都在 ReaderConcatController；
  // 这里只负责「何时恢复」的决策（读取锚点 + 各类互斥守卫 + 恢复提示）。

  /// 帧末恢复滚动模式锚点（模式切换/目录书签跳转用）。
  Future<void> _restoreScrollAnchorDeferred(ReadingAnchor anchor) async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || anchor.chapterUrl != _currentChapter.url) return;
    final restored = await _concat.restoreAnchor(anchor);
    if (restored && mounted) {
      _concat.markAnchorTrackingAtCurrentPosition();
    }
  }

  /// 恢复上次章内阅读位置（仅首次进入阅读页时经 [_handleScrollPosition] 触发）。
  Future<void> _restoreReadingAnchor() async {
    try {
      final anchor = await ref
          .read(novelRepositoryProvider)
          .getLastReadAnchor(widget.novel.url);
      if (!mounted || anchor == null) return;
      // 锚点不属于当前打开的章节（如从章节列表点了别的章）→ 不恢复
      if (anchor.chapterUrl != _currentChapter.url) return;
      if (ref.read(readerEditModeProvider)) return;
      if (widget.searchResult != null &&
          widget.searchResult!.chapterUrl == _currentChapter.url) {
        return;
      }
      final restored = await _concat.restoreAnchor(anchor);
      if (restored && mounted) {
        // 落位后把内存锚点重置为当前位置：退出兜底写的是恢复后的真实
        // 位置，而不是进入首帧（章首）那次采样
        _concat.markAnchorTrackingAtCurrentPosition();
        ToastUtils.showInfo('已回到上次阅读位置', context: context);
        LoggerService.instance.i(
          '恢复章内阅读位置: p=${anchor.paragraphIndex} r=${anchor.paragraphRatio}',
          category: LogCategory.ui,
          tags: ['reader', 'anchor', 'restore'],
        );
      }
    } catch (e, stackTrace) {
      LoggerService.instance.w(
        '恢复章内阅读位置失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.ui,
        tags: ['reader', 'anchor', 'restore-failed'],
      );
    }
  }

  // ========== 视口当前章检测与拼接（执行体在 ReaderConcatController） ==========

  /// 视口滚动跨入新章节：切换当前章并同步标题/进度/标注/预加载/全局内容状态。
  /// 由拼接控制器在滚动回调中检测到章节越界后回调（onCurrentChapterDetected）。
  void _setCurrentChapter(Chapter chapter) {
    final rawContent = _concat.rawContentOf(chapter.url);
    if (rawContent == null) return;
    _clearSelection();

    setState(() {
      _currentChapter = chapter;
      _currentChapterBookmark = null;
    });
    LoggerService.instance.i(
      '无限滚动切章: ${chapter.title}',
      category: LogCategory.ui,
      tags: ['reader', 'concat', 'chapter-switch'],
    );

    ref.read(readingContextProvider.notifier).state = ReadingContext(
      novelTitle: widget.novel.title,
      chapterTitle: chapter.title,
      novelUrl: widget.novel.url,
      chapterUrl: chapter.url,
    );

    // 始终同步全局内容状态到新当前章（快照/编辑保存依赖三者一致）。
    // 改写 diff 由 _onContentChangedForRewrite 按 _rewriteChapterUrl 过滤，
    // 不需要在这里跳过，否则改写期间跨章会让全局内容与当前章永久分叉。
    final notifier = ref.read(chapterContentStateNotifierProvider.notifier);
    notifier.setCurrentContext(chapter, widget.novel);
    notifier.setContent(rawContent);
    notifier.setLoading(false);
    notifier.setError('');

    // 进度上报与已读标记（收口到对应 Notifier）
    unawaited(
        _contentController.updateReadingProgress(widget.novel.url, chapter));
    unawaited(ref
        .read(chapterMutationProvider.notifier)
        .markChapterAsRead(widget.novel.url, chapter.url));
    unawaited(_loadMarksFor(chapter));
    unawaited(_loadBookmarkFor(chapter));
    // 以新当前章为锚点重排预加载队列
    unawaited(_startPreloadingChapters());

    // 切章后窗口外章节块可回收
    _concat.trimDistantBlocks();
  }

  /// 加载拼接章节内容（缓存优先，未命中走 HeadlessWebView 抓取并写缓存）。
  /// 抓取期间暂停预加载让出 WebView（与主章节加载一致）。
  /// 注入给拼接控制器使用（loadBlockContent 回调）。
  Future<String> _loadBlockContent(Chapter chapter) async {
    final preloadService = ref.read(preloadServiceProvider);
    preloadService.pause();
    try {
      return await _contentController.loadChapterRaw(chapter, widget.novel);
    } finally {
      preloadService.resume();
    }
  }

  /// 拼接章节块测高（TextPainter 纯计算，注入给拼接控制器）。
  ///
  /// 取代旧 Offstage 测量层：不再为测高挂载整章段落组件。
  /// 内容宽与 ListView 一致（屏宽 - 左右 16 padding）。
  double _measureConcatBlockHeight(ReaderChapterBlock block) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    return ChapterBlockMeasurer.blockHeight(
      context: context,
      dividerTitle: block.chapter.title,
      paragraphs: block.paragraphs,
      fontSize: _fontSize,
      contentWidth: ParagraphMetrics.listContentWidth(screenWidth),
    );
  }

  /// 组装正文分段（阅读模式 = 全部章节块；编辑模式 = 仅当前章）
  List<ReaderChapterSegment> _buildSegments(bool isEditMode) {
    final blocks = _concat.blocks;
    if (blocks.isEmpty) return const [];
    final currentUrl = _currentChapter.url;
    final Iterable<ReaderChapterBlock> blocksToShow =
        isEditMode ? blocks.where((b) => b.chapter.url == currentUrl) : blocks;
    return [for (final block in blocksToShow) _buildSegment(block, isEditMode)];
  }

  ReaderChapterSegment _buildSegment(
      ReaderChapterBlock block, bool isEditMode) {
    // 章节起点标记 key（0 高度条目携带，供视口检测/重定位）
    _concat.registerStartKey(block.chapter.url);

    var paragraphs = block.paragraphs;
    final pendingReveals = <int, String>{};
    // 改写揭示：旧文本占位 + 新文本目标，只作用于被改写章节的展示。
    // （原实现隐式作用于"当前显示内容"，多章拼接下必须显式锁定改写目标章节）
    final revealTargetUrl = _rewriteChapterUrl;
    if (!isEditMode &&
        revealTargetUrl != null &&
        block.chapter.url == revealTargetUrl &&
        _pendingReveals.isNotEmpty) {
      paragraphs = List.of(block.paragraphs);
      for (final entry in _pendingReveals.entries) {
        final i = entry.key;
        if (i >= paragraphs.length) continue;
        final oldText = _pendingOldTexts[i];
        if (oldText != null && oldText != paragraphs[i]) {
          paragraphs[i] = oldText;
        }
        pendingReveals[i] = entry.value;
      }
    }

    return ReaderChapterSegment(
      chapterUrl: block.chapter.url,
      chapterTitle: block.chapter.title,
      paragraphs: paragraphs,
      pendingReveals: pendingReveals,
    );
  }

  /// 拼接失败重试入口
  Widget _buildConcatRetryChip(String text, VoidCallback onRetry) {
    final theme = Theme.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onRetry,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface.withValues(alpha: 0.95),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
            ),
            boxShadow: [
              BoxShadow(
                color: theme.shadowColor.withValues(alpha: 0.15),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.refresh, size: 16, color: theme.colorScheme.primary),
              const SizedBox(width: 6),
              Text(
                text,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurface),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 拼接进行中提示
  Widget _buildConcatStatusChip(String text) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: theme.shadowColor.withValues(alpha: 0.15),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(width: 8),
          Text(text, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
  // ========== AutoScrollMixin 抽象字段实现 ==========

  @override
  ScrollController get scrollController => _scrollController;

  @override
  double get scrollSpeed => _scrollSpeed;
}
