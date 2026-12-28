/// 分页阅读会话编排（自 reader_screen.dart 抽离）。
///
/// 负责分页 surface 的一次性状态与副作用编排：
/// - 入场锚点 / 搜索结果定位 / 书签锚点 / 回退到末页的待执行跳转队列
/// - 切章加载期间保留旧页渲染快照（只展示、不接受交互）
/// - 当前页落定：触感、清选区、恢复提示、进度落库节流（deactivate 兜底）
/// - 跨章落定后同步渲染快照与进度
///
/// 页列表/当前页与翻页动画仍由 ReaderPageView 持有；跨章预取窗口由
/// ReaderPagedBook 持有；本类只编排屏幕级状态并回调注入的持久化/UI 钩子。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/providers/reader_state_providers.dart';
import '../models/chapter_paragraphs.dart';
import '../models/reader_page_navigation.dart';
import '../models/reader_paged_types.dart';
import '../models/reading_anchor.dart';
import '../models/search_result.dart';
import '../utils/reading_anchor_math.dart';
import 'reader_paged_book.dart';

/// 分页当前待渲染页快照（切章加载时可保留上一章旧页）。
typedef ReaderPagedRenderSnapshot = ({
  String chapterKey,
  List<String> paragraphs,
  int chapterIndex,
  bool available,
});

class ReaderPagedSessionController {
  ReaderPagedSessionController({
    required ReaderPageNavigation pageController,
    required ReaderPagedBook book,
    required bool Function() isMounted,
    required void Function(VoidCallback fn) setState,
    required String Function() currentChapterUrl,
    required int Function() currentChapterIndex,
    required Future<void> Function(ReadingAnchor anchor) writeAnchor,
    required Future<void> Function(int chapterIndex) updateReadProgress,
    required VoidCallback onHaptic,
    required void Function(String message) showInfo,
  })  : _pageController = pageController,
        _book = book,
        _isMounted = isMounted,
        _setState = setState,
        _currentChapterUrl = currentChapterUrl,
        _currentChapterIndex = currentChapterIndex,
        _writeAnchor = writeAnchor,
        _updateReadProgress = updateReadProgress,
        _onHaptic = onHaptic,
        _showInfo = showInfo;

  final ReaderPageNavigation _pageController;
  final ReaderPagedBook _book;
  final bool Function() _isMounted;
  final void Function(VoidCallback fn) _setState;
  final String Function() _currentChapterUrl;
  final int Function() _currentChapterIndex;
  final Future<void> Function(ReadingAnchor anchor) _writeAnchor;
  final Future<void> Function(int chapterIndex) _updateReadProgress;
  final VoidCallback _onHaptic;
  final void Function(String message) _showInfo;

  // ─── 跨章边界探测 / 解析（ReaderPageView 回调入口）────────────

  /// 当前章某方向是否存在相邻章（同步判定全书边界）。
  bool hasBoundary(int direction) => _book.hasNeighbor(direction);

  /// 同步探测已预取并预分页的跨章目标页。
  ReaderBoundaryTarget? peekBoundary(int direction) {
    final data = _book.peekNeighbor(direction);
    if (data == null) return null;
    return _targetFrom(data, direction);
  }

  /// 异步解析跨章目标页（未就绪/失败重试时由视图触发；失败抛出）。
  Future<ReaderBoundaryTarget?> resolveBoundary(int direction) async {
    final data = await _book.requestNeighbor(direction);
    if (data == null) return null;
    return _targetFrom(data, direction);
  }

  ReaderBoundaryTarget _targetFrom(ReaderPagedChapterData data, int direction) {
    return ReaderBoundaryTarget(
      chapterKey: data.chapterUrl,
      chapterIndex: data.chapterIndex,
      rawParagraphs: data.rawParagraphs,
      pageIndex: direction < 0 ? data.pageCount - 1 : 0,
      content: data.content,
      displayParagraphs: data.displayParagraphs,
      pages: data.pages,
    );
  }

  // ─── 一次性跳转/锚点状态 ──────────────────────────────────────

  ReadingAnchor? _initialAnchor;
  bool _anchorEntryRestore = false;
  bool _anchorToastPending = false;
  bool _entryResolutionComplete = false;
  bool _searchJumpPending = true;
  bool _jumpLastOnReady = false;
  ({int paragraphIndex, double ratio})? _pendingAnchorJump;

  ReadingAnchor? get initialAnchor => _initialAnchor;
  bool get entryResolutionComplete => _entryResolutionComplete;

  /// 入场锚点读取/搜索跳转决策完成。完成前所有进度写入都被门控。
  void completeEntryResolution() {
    if (_entryResolutionComplete) return;
    _entryResolutionComplete = true;
    if (_initialAnchor == null && _renderedChapterKey == _currentChapterUrl()) {
      schedulePersist();
    }
  }

  // ─── 切章保留旧页渲染快照 ─────────────────────────────────────

  String? _renderedChapterKey;
  String? _renderedContent;
  List<String> _renderedParagraphs = const [];
  int _renderedChapterIndex = 0;

  // ─── 落定 / 触感 / 落库节流 ───────────────────────────────────

  bool _hasSettled = false;
  String? _lastSettledChapter;
  int? _lastSettledPage;
  int _displayedPage = 0;
  Timer? _persistTimer;

  /// 写入当前分页锚点与章节进度（节流定时器 / deactivate 兜底共用）。
  void persistProgress() {
    if (!_entryResolutionComplete) return;
    // 切章加载期间保留的是上一章页面，不能把旧页坐标写入新章。
    if (_renderedChapterKey != _currentChapterUrl()) return;
    final String chapterUrl = _currentChapterUrl();
    final anchor = _pageController.currentAnchor(chapterUrl);
    if (anchor != null) {
      unawaited(_writeAnchor(anchor));
    }
    final int index = _currentChapterIndex();
    if (index >= 0) {
      unawaited(_updateReadProgress(index));
    }
  }

  void schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 500), () {
      if (!_isMounted()) return;
      persistProgress();
    });
  }

  /// deactivate 兜底：取消耗时节流并立即落库。
  void flushPersist() {
    _persistTimer?.cancel();
    _persistTimer = null;
    persistProgress();
  }

  void dispose() {
    _persistTimer?.cancel();
    _persistTimer = null;
  }

  // ─── 入场锚点 ────────────────────────────────────────────────

  /// 继续阅读入场恢复的锚点（应用后弹「已回到上次阅读位置」）。
  void setRestoreAnchor(ReadingAnchor anchor) {
    _initialAnchor = anchor;
    _anchorEntryRestore = true;
  }

  /// 模式切换/编辑退出恢复的锚点（不弹恢复提示、不消费搜索跳转）。
  void setSurfaceAnchor(ReadingAnchor? anchor) {
    _initialAnchor = anchor;
    _anchorEntryRestore = false;
    _anchorToastPending = false;
    _searchJumpPending = false;
    _entryResolutionComplete = anchor == null;
    if (anchor == null && _renderedChapterKey == _currentChapterUrl()) {
      schedulePersist();
    }
  }

  /// ReaderPageView 应用入场锚点后调用；返回是否需要补弹恢复提示。
  bool consumeInitialAnchorApplied() {
    _entryResolutionComplete = true;
    final bool shouldToast = _anchorEntryRestore;
    _initialAnchor = null;
    _anchorEntryRestore = false;
    if (!shouldToast) return false;
    _anchorToastPending = true;
    return true;
  }

  /// 消费待展示的恢复提示（同帧 settle 已消费时返回 false）。
  bool consumeAnchorToast() {
    if (!_anchorToastPending) return false;
    _anchorToastPending = false;
    return true;
  }

  // ─── 导航重置 ────────────────────────────────────────────────

  void resetForNavigation({
    required String targetChapterUrl,
    ({int paragraphIndex, double ratio})? anchorJump,
    required bool jumpToLastPage,
    required String? searchResultChapterUrl,
  }) {
    _entryResolutionComplete = true;
    _displayedPage = 0;
    _hasSettled = false;
    _pendingAnchorJump = anchorJump;
    _jumpLastOnReady = jumpToLastPage;
    _searchJumpPending = searchResultChapterUrl == targetChapterUrl;
    // 旧入场锚点只属于初始章：切到别的章时清空，避免回到初始章时
    // 又意外跳回旧位置（锚点应由 onInitialAnchorApplied 一次性消费）。
    if (_initialAnchor?.chapterUrl != targetChapterUrl) {
      _initialAnchor = null;
      _anchorEntryRestore = false;
    }
  }

  // ─── 排版完成后的待执行跳转 ──────────────────────────────────

  void handlePagesReady({
    required String pageChapterKey,
    required int pageCount,
    required bool isLoading,
    required ChapterContentState contentState,
    required ChapterSearchResult? searchResult,
  }) {
    if (pageChapterKey != _currentChapterUrl() || isLoading) return;
    // 搜索命中定位（优先于旧锚点/书签）：只消费一次
    if (_searchJumpPending &&
        searchResult != null &&
        searchResult.chapterUrl == pageChapterKey) {
      _searchJumpPending = false;
      _jumpToSearchMatchPaged(searchResult, contentState.content);
      completeEntryResolution();
      return;
    }
    // 书签·笔记列表跳转：切章排版完成后定位到含锚点的页
    if (_pendingAnchorJump != null) {
      final jump = _pendingAnchorJump!;
      _pendingAnchorJump = null;
      _pageController.jumpToAnchor(
        ReadingAnchor(
          chapterUrl: pageChapterKey,
          paragraphIndex: jump.paragraphIndex,
          paragraphRatio: jump.ratio,
        ),
        pageChapterKey,
      );
      return;
    }
    // 入场锚点字段非法/越界时 ReaderPageView 不会回调“已应用”；排版完成
    // 后在此消费并打开进度门控，避免会话永久拒绝落库。
    if (_initialAnchor != null) {
      _initialAnchor = null;
      _anchorEntryRestore = false;
      _anchorToastPending = false;
      completeEntryResolution();
    }
    // 回退切章：落在本章最后一页
    if (_jumpLastOnReady) {
      _jumpLastOnReady = false;
      _pageController.jumpToPage(pageCount - 1);
    }
  }

  void _jumpToSearchMatchPaged(ChapterSearchResult result, String content) {
    final int absoluteOffset = result.firstMatchAbsoluteOffset ?? 0;
    final anchor = ReadingAnchorMath.anchorForCharOffset(
      chapterUrl: result.chapterUrl,
      content: content,
      charOffset: absoluteOffset,
    );
    if (anchor == null) return;
    _pageController.jumpToAnchor(anchor, _currentChapterUrl());
    _showInfo(
      result.matchCount > 0
          ? '已跳转到匹配位置 (${result.matchCount}处匹配)'
          : '已打开匹配章节 ${result.chapterTitle}',
    );
  }

  // ─── 页落定 / 跨章落定 ───────────────────────────────────────

  /// 章内页落定：触感去重、清选区、恢复提示、节流落库。
  void onPageSettled(int page, {required String chapterUrl}) {
    _setState(() => _displayedPage = page);
    if (_hasSettled &&
        _lastSettledChapter == chapterUrl &&
        _lastSettledPage != page) {
      _onHaptic();
    }
    _hasSettled = true;
    _lastSettledChapter = chapterUrl;
    _lastSettledPage = page;
    if (_anchorToastPending) {
      _anchorToastPending = false;
      _showInfo('已回到上次阅读位置');
    }
    // 节流落库：快速连续翻页只写最后稳定页（deactivate 时兜底立即落库）
    schedulePersist();
  }

  /// 跨章翻页落定：同步渲染快照/显示页/落定状态；屏幕负责更新章节上下文。
  void recordBoundarySettled({
    required ReaderBoundaryTarget target,
    required int pageIndex,
    required int chapterIndex,
    required String content,
  }) {
    final String chapterUrl = target.chapterKey;
    _renderedChapterKey = chapterUrl;
    _renderedContent = content;
    _renderedParagraphs = List<String>.of(target.rawParagraphs);
    _renderedChapterIndex = chapterIndex;
    _displayedPage = pageIndex;
    final bool moved =
        _lastSettledChapter != chapterUrl || _lastSettledPage != pageIndex;
    if (_hasSettled && moved) {
      _onHaptic();
    }
    _hasSettled = true;
    _lastSettledChapter = chapterUrl;
    _lastSettledPage = pageIndex;
    // 跨章跳转属于显式切章：清掉只属于初始章的一次性跳转/提示。
    _initialAnchor = null;
    _anchorEntryRestore = false;
    _anchorToastPending = false;
    _searchJumpPending = false;
    _pendingAnchorJump = null;
    _jumpLastOnReady = false;
    schedulePersist();
  }

  // ─── 渲染快照 / 百分比 ───────────────────────────────────────

  /// 解析当前分页渲染快照：内容就绪时更新快照，加载中保留旧章页面。
  ReaderPagedRenderSnapshot resolveRenderSnapshot({
    required String currentChapterUrl,
    required int currentChapterIndex,
    required ChapterContentState contentState,
    required bool effectiveLoading,
    required bool hasContent,
  }) {
    final String content = contentState.content;
    if (hasContent &&
        (_renderedChapterKey != currentChapterUrl ||
            !identical(_renderedContent, content))) {
      _renderedChapterKey = currentChapterUrl;
      _renderedContent = content;
      _renderedParagraphs =
          content.isEmpty ? const <String>[] : ChapterParagraphs.split(content);
      _renderedChapterIndex = currentChapterIndex;
    }
    final bool preserveOldPage = effectiveLoading &&
        _renderedChapterKey != null &&
        _renderedParagraphs.isNotEmpty;
    if (preserveOldPage) {
      return (
        chapterKey: _renderedChapterKey!,
        paragraphs: _renderedParagraphs,
        chapterIndex: _renderedChapterIndex,
        available: true,
      );
    }
    final List<String> paragraphs =
        content.isEmpty ? const <String>[] : ChapterParagraphs.split(content);
    return (
      chapterKey: currentChapterUrl,
      paragraphs: paragraphs,
      chapterIndex: currentChapterIndex,
      available: hasContent,
    );
  }

  /// 全书阅读百分比（章序 + 章内页比例），顶栏与进度线共用口径。
  int chapterPercent({
    required int currentChapterIndex,
    required int totalChapters,
  }) {
    if (totalChapters <= 0) return 0;
    final int index = currentChapterIndex < 0 ? 0 : currentChapterIndex;
    if (totalChapters <= 1) return 100;
    final int pageCount = _pageController.pageCount;
    final double inChapter = pageCount <= 0
        ? 0
        : (_displayedPage.clamp(0, pageCount - 1) + 1) / pageCount;
    return (((index + inChapter) / totalChapters) * 100).round().clamp(0, 100);
  }
}
