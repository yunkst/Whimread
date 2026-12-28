part of 'reader_page_view.dart';

extension _ReaderPageViewLayout on _ReaderPageViewState {
  // ─── 排版（build 内执行；按 key 幂等）──────────────────────────

  String _contentKeyFor(List<String> paragraphs) =>
      '${paragraphs.length}:${Object.hashAll(paragraphs)}';

  String _contentKey() {
    final paragraphs = _activeRawParagraphs;
    if (!identical(paragraphs, _contentKeySource)) {
      _contentKeySource = paragraphs;
      _cachedContentKey = _contentKeyFor(paragraphs);
    }
    return _cachedContentKey;
  }

  String _layoutKeyFor({
    required String chapterKey,
    required String contentKey,
    required Size contentSize,
  }) {
    final TextScaler textScaler = MediaQuery.textScalerOf(context);
    return '$chapterKey|${widget.settings.layoutKey}|'
        '${contentSize.width.round()}x${contentSize.height.round()}|'
        '$textScaler|$contentKey';
  }

  String _currentLayoutKey() {
    return _layoutKeyFor(
      chapterKey: _activeChapterKey,
      contentKey: _contentKey(),
      contentSize: _contentSize,
    );
  }

  /// 首次排版同步完成；后续正文/设置/视口变化延到帧末，保留旧页一帧。
  void _requestRelayout() {
    if (_viewport == Size.zero) return;
    final key = _currentLayoutKey();
    if (key == _layoutKey || _relayoutScheduled) return;
    // 视口/排版参数变化必须同帧重排：旧页是按旧几何量出的，直接套到新
    // 约束下可能溢出。仅正文/章节变化延至帧末，保留旧页一帧。
    final bool geometryChanged = _laidOutContentSize != _contentSize ||
        _laidOutSettingsKey != widget.settings.layoutKey;
    if (_layoutKey == null || geometryChanged) {
      _relayout();
      return;
    }
    _relayoutScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _relayoutScheduled = false;
      if (!mounted || _currentLayoutKey() == _layoutKey) return;
      _relayout();
      _setState(() {});
    });
  }

  void _relayout() {
    if (_viewport == Size.zero) return;
    final TextScaler textScaler = MediaQuery.textScalerOf(context);
    // 正文内容也进 key：按标注重写/AI 局部替换后内容变化但排版参数/尺寸
    // 不变时必须重排（此前 key 不变直接 return，分页仍显示旧正文）。
    final String key = _currentLayoutKey();
    if (key == _layoutKey) return;
    // 同章判定必须在重排前做（_lastLayoutChapterKey 随后更新）：
    // 字号排版变化、以及键盘/系统栏隐显引起的视口高度变化都走这里，
    // 验收缺陷「翻页后呼出菜单即回跳页首」就是后者触发的。
    final bool sameChapter = _lastLayoutChapterKey == _activeChapterKey;
    // 旧排版的当前页首锚点必须在覆盖 _pages 之前捕获，否则“保持页首行”
    // 会退化成保持页码（字号变化时跳到别的正文位置）。
    final (int, int)? oldPos = sameChapter && _pages.isNotEmpty
        ? ReaderPaginator.positionForPage(_pages, _page)
        : null;
    _lastLayoutChapterKey = _activeChapterKey;
    _layoutKey = key;
    _laidOutContentSize = _contentSize;
    _laidOutSettingsKey = widget.settings.layoutKey;

    _display = [
      for (final String raw in _activeRawParagraphs)
        if (raw.trim().isNotEmpty)
          ParagraphMetrics.pageParagraphText(raw.trim(),
              indent: widget.settings.indent),
    ];
    _pages = ReaderPaginator.layout(ReaderPaginationInput(
      paragraphs: _display,
      style: ParagraphMetrics.pageBodyStyle(settings: widget.settings),
      textScaler: textScaler,
      contentSize: _contentSize,
    ));

    int page = 0;
    bool anchorJustApplied = false;
    if (!_anchorApplied &&
        widget.initialAnchor != null &&
        widget.initialAnchor!.chapterUrl == _activeChapterKey &&
        widget.initialAnchor!.paragraphIndex < _display.length) {
      // 入场恢复锚点（只生效一次）
      final anchor = widget.initialAnchor!;
      final int offset = _charOffsetForAnchor(anchor);
      page = ReaderPaginator.pageForPosition(
              _pages, anchor.paragraphIndex, offset) ??
          0;
      _anchorApplied = true;
      anchorJustApplied = true;
    } else if (!_anchorApplied && widget.initialAnchor != null) {
      // 锚点不属于当前章：视为已消费，避免后续无关重排反复尝试。
      _anchorApplied = true;
    } else if (oldPos != null && _pages.isNotEmpty) {
      // 同章重排：按旧页首的（段号, 段内偏移）在新排版中重新定位。
      page = _nearestPageForPosition(oldPos.$1, oldPos.$2);
    }
    _page = page.clamp(0, _pages.length - 1);
    // 排版结果变了 → 页面内容子树整体失效，下一帧按新分页重建缓存。
    _invalidatePageCache();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (anchorJustApplied) widget.onInitialAnchorApplied?.call();
      widget.onPagesReady?.call(_pages.length);
      widget.onLayoutMetricsChanged?.call(ReaderPageLayoutMetrics(
        settings: widget.settings,
        contentSize: _contentSize,
        textScaler: textScaler,
      ));
      // 首次排版（build 期不能直接回调父层）→ 帧末补发落定
      if (_settlePending) _fireSettled();
    });
  }

  /// 旧页首在新排版中的落页：优先选择「页首位置最接近旧页首」的页
  /// （包含页起点可能远早于旧页首，例如视口变高后旧页首被吸收进新第 0 页；
  /// 此时下一页页首更接近原阅读位置）。
  int _nearestPageForPosition(int paragraphIndex, int charOffset) {
    final int fallback = _page.clamp(0, _pages.length - 1);
    final int? containing =
        ReaderPaginator.pageForPosition(_pages, paragraphIndex, charOffset);
    if (containing == null) return fallback;
    final pos = ReaderPaginator.positionForPage(_pages, containing);
    if (pos == null) return containing;
    if (pos.$1 == paragraphIndex && pos.$2 == charOffset) return containing;
    final int next = containing + 1;
    if (next < _pages.length) {
      final np = ReaderPaginator.positionForPage(_pages, next);
      if (np != null && np.$1 == paragraphIndex) {
        final int dNext = (np.$2 - charOffset).abs();
        final int dCur =
            pos.$1 == paragraphIndex ? (charOffset - pos.$2).abs() : 1 << 30;
        if (dNext < dCur) return next;
      }
    }
    return containing;
  }

  // ─── 锚点 ─────────────────────────────────────────────────────

  ReadingAnchor? _currentAnchor(String chapterUrl) {
    final pos = ReaderPaginator.positionForPage(_pages, _page);
    if (pos == null) return null;
    final String text = _display[pos.$1];
    final double ratio = ReaderPaginator.verticalRatioForCharOffset(
      text: text,
      charOffset: pos.$2,
      style: ParagraphMetrics.pageBodyStyle(settings: widget.settings),
      textScaler: MediaQuery.textScalerOf(context),
      width: _contentSize.width,
    );
    return ReadingAnchor(
      chapterUrl: chapterUrl,
      paragraphIndex: pos.$1,
      paragraphRatio: ratio,
    );
  }

  int _charOffsetForAnchor(ReadingAnchor anchor) {
    final text = _display[anchor.paragraphIndex];
    if (anchor.semanticVersion == null) {
      // 旧分页数据：比例是字符占比；下次 currentAnchor 写回即迁移为垂直比例。
      return (anchor.paragraphRatio * text.length).round();
    }
    return ReaderPaginator.charOffsetForVerticalRatio(
      text: text,
      verticalRatio: anchor.paragraphRatio,
      style: ParagraphMetrics.pageBodyStyle(settings: widget.settings),
      textScaler: MediaQuery.textScalerOf(context),
      width: _contentSize.width,
    );
  }

  void _jumpTo(int page) {
    if (_busy) return;
    final int target = page.clamp(0, _pages.length - 1);
    _setState(() {
      _incomingPage = null;
      _crossTarget = null;
      _crossData = null;
      _incomingIsBase = false;
      _boundaryRetryVisible = false;
      _page = target;
    });
    _fireSettled();
  }

  /// 定位到含章内锚点的页（书签·笔记列表跳转用）
  void _jumpToAnchor(ReadingAnchor anchor, String chapterUrl) {
    if (anchor.chapterUrl != chapterUrl ||
        chapterUrl != _activeChapterKey ||
        _lastLayoutChapterKey != _activeChapterKey ||
        anchor.paragraphIndex < 0 ||
        anchor.paragraphIndex >= _display.length) {
      return;
    }
    final int offset = _charOffsetForAnchor(anchor);
    final int? page =
        ReaderPaginator.pageForPosition(_pages, anchor.paragraphIndex, offset);
    if (page != null) _jumpTo(page);
  }
}
