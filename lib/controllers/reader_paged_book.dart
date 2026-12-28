/// 分页阅读会话窗口：跨章预取、预分页与 LRU 页缓存。
///
/// 以「当前章」为锚点维护窗口：
/// - 当前章正文由既有加载链路（ReaderContentController.loadChapter）提供
///   并同步进来，不经过本控制器写全局内容状态；
/// - 上下相邻章节通过注入的 [loadChapterRaw] 在后台预取（缓存优先，
///   未命中走 HeadlessWebView；不得暂停/恢复 PreloadService），并复用
///   [paginateChapter] + [ReaderPageCache] 预分页。
///
/// 页缓存 key 必须包含：
/// `chapterUrl + settings.layoutKey + contentSize + textScaler + 正文 hash`。
/// 排版参数、几何或内容变化时整体/按章失效；快速连续翻章通过世代号
/// 丢弃陈旧异步任务，避免旧任务写回当前窗口。
library;

import 'dart:async';

import 'package:flutter/painting.dart';

import '../models/chapter.dart';
import '../models/reader_display_settings.dart';
import '../models/chapter_paragraphs.dart';
import '../models/paragraph_metrics.dart';
import '../services/reader_pagination/reader_paginator.dart';

/// 分页排版输入快照（章节正文之外决定分页结果的全部参数）。
class ReaderPagedLayoutSpec {
  /// 完整显示设置（样式/缩进取自其中；布局缓存只跟 [layoutKey] 变化）。
  final ReaderDisplaySettings settings;

  /// 正文可用区域（与 ReaderPageView 的 contentSize 同源）。
  final Size contentSize;

  /// 系统字体缩放（与渲染同源）。
  final TextScaler textScaler;

  const ReaderPagedLayoutSpec({
    required this.settings,
    required this.contentSize,
    required this.textScaler,
  });

  /// 分页结果签名：背景/动画等不影响排版，故意不参与。
  String get signature => '${settings.layoutKey}|'
      '${contentSize.width.round()}x${contentSize.height.round()}|$textScaler';

  @override
  bool operator ==(Object other) =>
      other is ReaderPagedLayoutSpec && other.signature == signature;

  @override
  int get hashCode => signature.hashCode;
}

/// 一章已完成预分页的本地窗口数据。
class ReaderPagedChapterData {
  final Chapter chapter;
  final String chapterUrl;
  final int chapterIndex;
  final String content;

  /// 按 '\n' 拆分并过滤空行后的原始段落。
  final List<String> rawParagraphs;

  /// 已按缩进设置补足的展示段落（与 ReaderPageView 渲染文本一致）。
  final List<String> displayParagraphs;

  /// 分页结果（至少一页）。
  final List<ReaderPageLayout> pages;

  const ReaderPagedChapterData({
    required this.chapter,
    required this.chapterUrl,
    required this.chapterIndex,
    required this.content,
    required this.rawParagraphs,
    required this.displayParagraphs,
    required this.pages,
  });

  int get pageCount => pages.length;
}

/// 陈旧预取/预分页任务被世代或内容版本取消。
class ReaderPagedTaskCancelled implements Exception {
  const ReaderPagedTaskCancelled();

  @override
  String toString() => 'ReaderPagedTaskCancelled';
}

class _InFlightLoad {
  final int generation;
  final int contentVersion;
  final Future<String> future;

  const _InFlightLoad(this.generation, this.contentVersion, this.future);
}

/// 分页窗口控制器（预取正文 + 预分页 + LRU 缓存 + 世代取消）。
class ReaderPagedBook {
  ReaderPagedBook({
    required List<Chapter> chapters,
    required Future<String> Function(Chapter chapter) loadChapterRaw,
    bool Function()? isMounted,
    int cacheCapacity = 6,
  })  : _chapters = List<Chapter>.unmodifiable(chapters),
        _loadChapterRaw = loadChapterRaw,
        _isMounted = isMounted ?? (() => true),
        _pageCache = ReaderPageCache(capacity: cacheCapacity);

  final List<Chapter> _chapters;
  final Future<String> Function(Chapter chapter) _loadChapterRaw;
  final bool Function() _isMounted;
  final ReaderPageCache _pageCache;

  ReaderPagedLayoutSpec? _layout;
  int _generation = 0;
  bool _disposed = false;
  String? _currentUrl;
  int? _currentIndex;

  /// 已加载正文（仅本地窗口缓存，不触碰全局 chapterContentStateNotifier）。
  final Map<String, String> _contents = {};

  /// 当前排版下的预分页结果。
  final Map<String, ReaderPagedChapterData> _prepared = {};

  /// 在途正文加载（同世代同章节去重）。
  final Map<String, _InFlightLoad> _inFlight = {};

  /// 每章内容版本：updateContent 后陈旧加载结果不得覆盖新内容。
  final Map<String, int> _contentVersions = {};

  // ─── 只读状态（测试与上层诊断）───────────────────────────────

  bool get isDisposed => _disposed;
  int get generation => _generation;
  int get preparedCount => _prepared.length;
  int get pageCacheLength => _pageCache.length;

  // ─── 缓存 key / hash ─────────────────────────────────────────
  /// 页缓存 key：章节 URL + 排版参数 + 内容尺寸 + 字体缩放 + 正文 hash。
  static String cacheKeyFor({
    required String chapterUrl,
    required String content,
    required ReaderDisplaySettings settings,
    required Size contentSize,
    required TextScaler textScaler,
  }) {
    return '$chapterUrl|${settings.layoutKey}|'
        '${contentSize.width.round()}x${contentSize.height.round()}|'
        '$textScaler|${contentHash(content)}';
  }

  /// 正文内容 hash（FNV-1a 32 位，进程内稳定，用于页缓存 key）。
  static String contentHash(String content) {
    int hash = 0x811c9dc5;
    for (final int unit in content.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  // ─── 窗口 / 布局状态 ─────────────────────────────────────────

  /// 更新排版输入；签名变化时清空页缓存与预分页窗口。返回是否失效。
  bool updateLayout(ReaderPagedLayoutSpec spec) {
    if (_disposed) return false;
    final current = _layout;
    if (current != null && current.signature == spec.signature) {
      // 背景/动画变化不影响排版；仍同步最新 settings 引用，便于后续排版。
      _layout = spec;
      return false;
    }
    _layout = spec;
    _pageCache.clear();
    _prepared.clear();
    return true;
  }

  /// 切换当前章（由既有主加载链路完成后调用）。
  ///
  /// 切换章节会自增世代并清理旧在途任务登记；旧任务完成时因世代不匹配
  /// 不会写回本地窗口。可在切换时携带当前章正文，避免重复加载。
  void setCurrentChapter(Chapter chapter, {String? content}) {
    if (_disposed) return;
    final url = chapter.url;
    final index = _chapters.indexWhere((c) => c.url == url);
    final bool chapterChanged = _currentUrl != url;
    if (chapterChanged) {
      _currentUrl = url;
      _currentIndex = index >= 0 ? index : null;
      _generation++;
      _inFlight.clear();
      _pruneToWindow();
    }
    if (content != null) {
      updateContent(url, content);
    }
  }

  /// 同步某章最新正文（编辑/刷新/改写后调用）；内容变化时失效旧分页缓存。
  void updateContent(String chapterUrl, String content) {
    if (_disposed) return;
    if (_contents[chapterUrl] == content) return;
    _contentVersions[chapterUrl] = (_contentVersions[chapterUrl] ?? 0) + 1;
    _contents[chapterUrl] = content;
    _prepared.remove(chapterUrl);
    // 旧 key 含旧正文 hash 已不可命中；清表确保不残留旧页。
    _pageCache.clear();
  }

  /// 收到章节正文 revision：即使文本相同也丢弃旧正文、预分页与页缓存，
  /// 并取消该章在途加载，确保下一次请求重新读取最新正文。
  void invalidateContent(String chapterUrl) {
    if (_disposed) return;
    _contentVersions[chapterUrl] = (_contentVersions[chapterUrl] ?? 0) + 1;
    _inFlight.remove(chapterUrl);
    _contents.remove(chapterUrl);
    _prepared.remove(chapterUrl);
    _pageCache.clear();
  }

  /// 指定章节是否存在可预取/可请求的相邻章。
  bool hasNeighbor(int direction) => _neighborChapter(direction) != null;

  Chapter? _neighborChapter(int direction) {
    final int? index = _currentIndex;
    if (index == null) return null;
    final int target = index + (direction > 0 ? 1 : -1);
    if (target < 0 || target >= _chapters.length) return null;
    return _chapters[target];
  }

  void _pruneToWindow() {
    final int? index = _currentIndex;
    if (index == null) {
      _prepared.clear();
      _contents.clear();
      return;
    }
    final Set<String> keep = {};
    for (final int i in [index - 1, index, index + 1]) {
      if (i >= 0 && i < _chapters.length) keep.add(_chapters[i].url);
    }
    _prepared.removeWhere((url, _) => !keep.contains(url));
    _contents.removeWhere((url, _) => !keep.contains(url));
  }

  // ─── 同步读取 / 异步请求边界页 ───────────────────────────────

  /// 同步探测相邻章是否已预取并预分页（已就绪返回数据，否则 null）。
  ReaderPagedChapterData? peekNeighbor(int direction) {
    if (_disposed || _layout == null) return null;
    final chapter = _neighborChapter(direction);
    if (chapter == null) return null;
    return _prepared[chapter.url];
  }

  /// 请求相邻章数据：已就绪立即返回；未就绪/失败后重试时重新加载。
  /// 返回 null 代表已到全书边界；失败抛出异常（调用方显示重试）。
  Future<ReaderPagedChapterData?> requestNeighbor(int direction) async {
    if (_disposed) throw const ReaderPagedTaskCancelled();
    final chapter = _neighborChapter(direction);
    if (chapter == null) return null;
    if (_layout == null) {
      throw StateError('分页排版几何尚未就绪');
    }
    final gen = _generation;
    try {
      final data = await _ensurePrepared(chapter, gen);
      if (_disposed || gen != _generation) {
        throw const ReaderPagedTaskCancelled();
      }
      return data;
    } catch (e) {
      rethrow;
    }
  }

  /// 后台预取并预分页当前章前后相邻章。
  ///
  /// 失败静默（窗口请求时再触发一次加载并显示重试）；调用方通常在
  /// 切换当前章、排版几何变化或正文变化后以 unawaited 触发。
  Future<void> prefetchAdjacent() async {
    if (_disposed) return;
    final int? index = _currentIndex;
    if (index == null) return;
    final int gen = _generation;
    final futures = <Future<void>>[];
    for (final int direction in const [-1, 1]) {
      final chapter = _neighborChapter(direction);
      if (chapter == null) continue;
      futures.add(_prefetchChapter(chapter, gen));
    }
    if (futures.isNotEmpty) await Future.wait(futures);
  }

  Future<void> _prefetchChapter(Chapter chapter, int gen) async {
    try {
      await _ensurePrepared(chapter, gen);
    } catch (_) {
      // 背景失败不抛给上层；边界请求会重试。
    }
  }

  Future<ReaderPagedChapterData?> _ensurePrepared(
    Chapter chapter,
    int gen,
  ) async {
    if (_disposed || gen != _generation) {
      throw const ReaderPagedTaskCancelled();
    }
    final String url = chapter.url;
    final ReaderPagedLayoutSpec? layout = _layout;
    if (layout != null) {
      final existing = _prepared[url];
      if (existing != null) return existing;
    }

    String? content = _contents[url];
    if (content == null) {
      content = await _loadContent(chapter, gen);
      if (_disposed || gen != _generation) {
        throw const ReaderPagedTaskCancelled();
      }
    }

    final ReaderPagedLayoutSpec? currentLayout = _layout;
    if (currentLayout == null) return null;

    late final ReaderPagedChapterData data;
    data = _paginate(chapter, content, currentLayout, gen);
    if (_disposed || gen != _generation) {
      throw const ReaderPagedTaskCancelled();
    }
    _prepared[url] = data;
    return data;
  }

  Future<String> _loadContent(Chapter chapter, int gen) {
    final String url = chapter.url;
    final int version = _contentVersions[url] ?? 0;
    final existing = _inFlight[url];
    if (existing != null &&
        existing.generation == gen &&
        existing.contentVersion == version) {
      return existing.future;
    }
    final Future<String> future = _performLoad(chapter, gen, version);
    final entry = _InFlightLoad(gen, version, future);
    _inFlight[url] = entry;
    unawaited(future.then<void>(
      (_) => _clearInFlight(url, entry),
      onError: (Object _, StackTrace __) => _clearInFlight(url, entry),
    ));
    return future;
  }

  void _clearInFlight(String url, _InFlightLoad entry) {
    if (identical(_inFlight[url], entry)) _inFlight.remove(url);
  }

  Future<String> _performLoad(Chapter chapter, int gen, int version) async {
    final String url = chapter.url;
    try {
      final String content = await _loadChapterRaw(chapter);
      if (_disposed ||
          gen != _generation ||
          !_isMounted() ||
          (_contentVersions[url] ?? 0) != version) {
        throw const ReaderPagedTaskCancelled();
      }
      _contents[url] = content;
      return content;
    } catch (e) {
      rethrow;
    }
  }

  ReaderPagedChapterData _paginate(
    Chapter chapter,
    String content,
    ReaderPagedLayoutSpec layout,
    int gen,
  ) {
    final List<String> rawParagraphs = ChapterParagraphs.split(content);
    final List<String> displayParagraphs = [
      for (final String raw in rawParagraphs)
        if (raw.trim().isNotEmpty)
          ParagraphMetrics.pageParagraphText(raw.trim(),
              indent: layout.settings.indent),
    ];
    final String key = cacheKeyFor(
      chapterUrl: chapter.url,
      content: content,
      settings: layout.settings,
      contentSize: layout.contentSize,
      textScaler: layout.textScaler,
    );
    List<ReaderPageLayout>? pages = _pageCache.get(key);
    if (pages == null) {
      pages = paginateChapter(
        rawParagraphs: rawParagraphs,
        settings: layout.settings,
        contentSize: layout.contentSize,
        textScaler: layout.textScaler,
      );
      if (_disposed || gen != _generation) {
        throw const ReaderPagedTaskCancelled();
      }
      _pageCache.put(key, pages);
    }
    final int index = _chapters.indexWhere((c) => c.url == chapter.url);
    return ReaderPagedChapterData(
      chapter: chapter,
      chapterUrl: chapter.url,
      chapterIndex: index >= 0 ? index : 0,
      content: content,
      rawParagraphs: rawParagraphs,
      displayParagraphs: displayParagraphs,
      pages: pages,
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _inFlight.clear();
    _contents.clear();
    _prepared.clear();
    _pageCache.clear();
  }
}
