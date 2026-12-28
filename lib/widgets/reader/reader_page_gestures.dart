part of 'reader_page_view.dart';

extension _ReaderPageViewGestures on _ReaderPageViewState {
  // ─── 翻页 ─────────────────────────────────────────────────────

  void _go(int delta) {
    if (_busy || _dragging || _boundaryLoading) return;
    final int target = _page + delta;
    if (target < 0) {
      _handleBoundary(-1);
      return;
    }
    if (target > _pages.length - 1) {
      _handleBoundary(1);
      return;
    }
    _animateTo(target, delta);
  }

  void _animateTo(int target, int delta) {
    final mode = widget.settings.pageTurnAnimation;
    if (mode == ReaderPageTurnAnimation.none || delta == 0) {
      _setState(() {
        _page = target;
        _incomingPage = null;
        _crossTarget = null;
        _crossData = null;
        _incomingIsBase = false;
        _boundaryRetryVisible = false;
      });
      _fireSettled();
      return;
    }
    _setState(() {
      _incomingPage = target;
      _crossTarget = null;
      _crossData = null;
      _incomingIsBase = false;
      _boundaryRetryVisible = false;
      _busy = true;
    });
    _turnCtrl.forward(from: 0.0);
    _onTurnCompleted(() {
      if (!mounted) return;
      _setState(() {
        _page = target;
        _incomingPage = null;
        _crossData = null;
        _crossTarget = null;
        _incomingIsBase = false;
        _busy = false;
      });
      _fireSettled();
    });
  }

  /// 上报页落定（父层写进度）。必须在 build 期之外调用。
  void _fireSettled() {
    _settlePending = false;
    if (mounted) widget.onPageSettled?.call(_page);
  }

  /// 动画播完（completed）回调一次并自动注销
  void _onTurnCompleted(VoidCallback onDone) {
    void handler(AnimationStatus status) {
      if (status != AnimationStatus.completed) return;
      _turnCtrl.removeStatusListener(handler);
      if (mounted) onDone();
    }

    _turnCtrl.addStatusListener(handler);
  }

  // ─── 章节边界跨章 ─────────────────────────────────────────────

  List<String> _displayForRaw(List<String> rawParagraphs) => [
        for (final String raw in rawParagraphs)
          if (raw.trim().isNotEmpty)
            ParagraphMetrics.pageParagraphText(raw.trim(),
                indent: widget.settings.indent),
      ];

  _CrossChapterPageData _resolveTargetData(
      ReaderBoundaryTarget target, int direction) {
    final List<String> display =
        target.displayParagraphs ?? _displayForRaw(target.rawParagraphs);
    List<ReaderPageLayout>? pages = target.pages;
    if (pages == null || pages.isEmpty) {
      pages = ReaderPaginator.layout(ReaderPaginationInput(
        paragraphs: display,
        style: ParagraphMetrics.pageBodyStyle(settings: widget.settings),
        textScaler: MediaQuery.textScalerOf(context),
        contentSize: _contentSize,
      ));
    }
    final int fallback = direction < 0 ? pages.length - 1 : 0;
    final int pageIndex =
        (target.pageIndex ?? fallback).clamp(0, pages.length - 1);
    return _CrossChapterPageData(
      display: display,
      pages: pages,
      pageIndex: pageIndex,
    );
  }

  void _handleBoundary(int direction) {
    if (_busy || _dragging || _boundaryLoading) return;
    _boundaryDirection = direction;
    if (_boundaryRetryVisible) {
      _setState(() => _boundaryRetryVisible = false);
    }
    final peek = widget.peekChapterBoundary;
    final resolve = widget.resolveChapterBoundary;
    if (peek == null && resolve == null) {
      // 旧接口回退（滚动/旧测试）：直接通知父层切章
      if (direction > 0) {
        widget.onRequestNextChapter?.call();
      } else {
        widget.onRequestPreviousChapter?.call();
      }
      return;
    }
    final canRequest = widget.canRequestChapterBoundary;
    if (canRequest != null && !canRequest(direction)) {
      widget.onChapterBoundaryEdge?.call(direction);
      return;
    }
    final target = peek?.call(direction);
    if (target != null) {
      _beginCrossTransition(target, direction);
      return;
    }
    if (resolve == null) {
      widget.onChapterBoundaryEdge?.call(direction);
      return;
    }
    unawaited(_requestBoundary(direction));
  }

  Future<void> _requestBoundary(int direction) async {
    final resolve = widget.resolveChapterBoundary;
    if (resolve == null) return;
    final int token = ++_boundaryRequestToken;
    _setState(() {
      _boundaryLoading = true;
      _boundaryRetryVisible = false;
      _boundaryDirection = direction;
    });
    try {
      final target = await resolve(direction);
      if (!mounted || token != _boundaryRequestToken) return;
      _setState(() => _boundaryLoading = false);
      if (target == null) {
        widget.onChapterBoundaryEdge?.call(direction);
        return;
      }
      _beginCrossTransition(target, direction);
    } catch (_) {
      if (!mounted || token != _boundaryRequestToken) return;
      _setState(() {
        _boundaryLoading = false;
        _boundaryRetryVisible = true;
        _boundaryDirection = direction;
      });
    }
  }

  void _beginCrossTransition(ReaderBoundaryTarget target, int direction) {
    final data = _resolveTargetData(target, direction);
    if (widget.settings.pageTurnAnimation == ReaderPageTurnAnimation.none) {
      _commitCrossChapter(target, data);
      return;
    }
    _setState(() {
      _boundaryRetryVisible = false;
      _crossTarget = target;
      _crossData = data;
      _crossDirection = direction;
      _incomingPage = null;
      _incomingIsBase = direction < 0 &&
          widget.settings.pageTurnAnimation == ReaderPageTurnAnimation.cover;
      _busy = true;
    });
    _turnCtrl.forward(from: 0.0);
    _onTurnCompleted(() {
      if (!mounted) return;
      final t = _crossTarget;
      final d = _crossData;
      if (t == null || d == null) {
        _setState(() {
          _busy = false;
          _crossTarget = null;
          _crossData = null;
          _incomingIsBase = false;
          _turnCtrl.value = 1.0;
        });
        return;
      }
      _commitCrossChapter(t, d);
    });
  }

  void _commitCrossChapter(
      ReaderBoundaryTarget target, _CrossChapterPageData data) {
    final String contentKey = _contentKeyFor(target.rawParagraphs);
    final String layoutKey = _layoutKeyFor(
      chapterKey: target.chapterKey,
      contentKey: contentKey,
      contentSize: _contentSize,
    );
    final int committedPage = data.pageIndex;
    _setState(() {
      _activeChapterKey = target.chapterKey;
      _activeChapterIndex = target.chapterIndex;
      _activeRawParagraphs = target.rawParagraphs;
      _contentKeySource = target.rawParagraphs;
      _cachedContentKey = contentKey;
      _display = data.display;
      _pages = data.pages;
      _page = committedPage;
      _layoutKey = layoutKey;
      _lastLayoutChapterKey = target.chapterKey;
      _laidOutContentSize = _contentSize;
      _laidOutSettingsKey = widget.settings.layoutKey;
      _anchorApplied = true;
      _settlePending = false;
      _incomingPage = null;
      _crossTarget = null;
      _crossData = null;
      _incomingIsBase = false;
      _busy = false;
      _dragging = false;
      _dragDir = 0;
      _dragDx = 0;
      _dragBoundaryOnly = false;
      _boundaryLoading = false;
      _boundaryRetryVisible = false;
      _boundaryRequestToken++;
      _turnCtrl.value = 1.0;
      _widgetSyncPending = widget.chapterKey != target.chapterKey;
    });
    widget.onChapterBoundarySettled?.call(target, committedPage);
  }

  void _retryBoundary() {
    if (_busy || _boundaryLoading) return;
    final int direction = _boundaryDirection;
    if (_boundaryRetryVisible) {
      _setState(() => _boundaryRetryVisible = false);
    }
    _handleBoundary(direction);
  }

  // ─── 手势 ─────────────────────────────────────────────────────

  double get _pageWidth {
    final width = _viewport.width - widget.pageInsets.horizontal;
    return width <= 0 ? 1 : width;
  }

  void _handleTapUp(TapUpDetails details) {
    if (_busy || _dragging || _boundaryLoading) return;
    if (!(widget.tapToTurnPages ?? widget.settings.tapToTurnPages)) {
      // 关闭点击翻页：任意位置点击只切换菜单（选区由父层/胶囊屏障先清）
      widget.onCenterTap?.call();
      return;
    }
    final contentLeft = widget.pageInsets.left;
    final fx =
        ((details.localPosition.dx - contentLeft) / _pageWidth).clamp(0.0, 1.0);
    switch (ReaderPageTapZones.zoneAt(fx)) {
      case ReaderTapZone.previous:
        _go(-1);
      case ReaderTapZone.next:
        _go(1);
      case ReaderTapZone.menu:
        widget.onCenterTap?.call();
    }
  }

  void _dragStart(DragStartDetails d) {
    if (_busy ||
        _boundaryLoading ||
        widget.settings.pageTurnAnimation == ReaderPageTurnAnimation.none) {
      return;
    }
    _dragging = true;
    _dragDx = 0;
    _dragDir = 0;
    _dragBoundaryOnly = false;
  }

  void _dragMove(DragUpdateDetails d) {
    if (!_dragging || _busy) return;
    _dragDx += d.delta.dx;
    final double pageW = _pageWidth;
    if (_dragDir == 0 && _dragDx.abs() > 12) {
      final int dir = _dragDx < 0 ? 1 : -1;
      final int target = _page + dir;
      if (target < 0 || target > _pages.length - 1) {
        // 章节边界：预取就绪则跟手预览跨章目标页；否则只记录方向，
        // 松手越过阈值后触发异步加载（保留当前页 + 轻量提示）。
        final peek = widget.peekChapterBoundary;
        final canRequest = widget.canRequestChapterBoundary;
        final ReaderBoundaryTarget? peeked =
            (peek != null && (canRequest == null || canRequest(dir)))
                ? peek(dir)
                : null;
        if (peeked != null) {
          final data = _resolveTargetData(peeked, dir);
          _setState(() {
            _dragDir = dir;
            _incomingPage = null;
            _crossTarget = peeked;
            _crossData = data;
            _crossDirection = dir;
            _incomingIsBase = dir < 0 &&
                widget.settings.pageTurnAnimation ==
                    ReaderPageTurnAnimation.cover;
            _dragBoundaryOnly = false;
          });
        } else {
          _setState(() {
            _dragDir = dir;
            _incomingPage = null;
            _crossTarget = null;
            _crossData = null;
            _incomingIsBase = false;
            _dragBoundaryOnly = true;
          });
        }
      } else {
        _setState(() {
          _dragDir = dir;
          _incomingPage = target;
          _crossTarget = null;
          _crossData = null;
          _incomingIsBase = dir < 0 &&
              widget.settings.pageTurnAnimation ==
                  ReaderPageTurnAnimation.cover;
          _dragBoundaryOnly = false;
        });
      }
    }
    if (_dragDir != 0 && !_dragBoundaryOnly) {
      // 拖拽进度直接驱动控制器：AnimatedBuilder 逐帧重建变换小层，
      // 页面内容静态复用，拖拽帧无整页 rebuild。
      _turnCtrl.value =
          (_dragDx.abs() / (pageW == 0 ? 1 : pageW)).clamp(0.0, 1.0);
    }
  }

  void _dragEnd(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    final int dir = _dragDir;
    if (dir == 0) {
      _dragDx = 0;
      _dragBoundaryOnly = false;
      return;
    }
    final double pageW = _pageWidth;
    final double progress = (_dragDx.abs() / pageW).clamp(0.0, 1.0);
    final bool fast = d.velocity.pixelsPerSecond.dx.abs() > 500;
    final bool commit = fast || progress > 0.25;
    _dragDx = 0;

    if (_dragBoundaryOnly) {
      // 边界未就绪：没有跟手预览；松手提交后进入异步加载（锁定/提示）。
      _dragDir = 0;
      _dragBoundaryOnly = false;
      if (commit) {
        _handleBoundary(dir);
      } else if (mounted) {
        _setState(() {
          _crossTarget = null;
          _crossData = null;
          _incomingIsBase = false;
        });
      }
      return;
    }

    final ReaderBoundaryTarget? crossTarget = _crossTarget;
    final _CrossChapterPageData? crossData = _crossData;
    final int? localIncoming = _incomingPage;
    if (localIncoming == null && crossData == null) {
      _dragDir = 0;
      if (mounted) {
        _setState(() {
          _incomingPage = null;
          _crossTarget = null;
          _crossData = null;
          _incomingIsBase = false;
        });
      }
      return;
    }

    if (commit) {
      _setState(() => _busy = true);
      // 从拖拽进度续播到完成（拖拽进度即动画完成度；同一控制器同一数值
      // 起点，续播与跟手视觉连续）
      _onTurnCompleted(() {
        if (!mounted) return;
        if (crossTarget != null && crossData != null) {
          _commitCrossChapter(crossTarget, crossData);
        } else {
          _setState(() {
            _page = localIncoming!;
            _incomingPage = null;
            _crossTarget = null;
            _crossData = null;
            _incomingIsBase = false;
            _busy = false;
            _dragging = false;
            _dragDir = 0;
          });
          _fireSettled();
        }
      });
      _turnCtrl.forward();
    } else {
      // 弹回：从当前拖拽进度倒放回 0（dismissed = 完全复位；控制器 value
      // 已停在拖拽进度，无需再赋值）
      _setState(() => _busy = true);
      _onTurnDismissed(() {
        if (!mounted) return;
        _setState(() {
          _incomingPage = null;
          _crossTarget = null;
          _crossData = null;
          _incomingIsBase = false;
          _busy = false;
          _dragDir = 0;
        });
      });
      _turnCtrl.reverse();
    }
  }

  void _onTurnDismissed(VoidCallback onDone) {
    void handler(AnimationStatus status) {
      if (status != AnimationStatus.dismissed) return;
      _turnCtrl.removeStatusListener(handler);
      if (mounted) onDone();
    }

    _turnCtrl.addStatusListener(handler);
  }

  void _dragCancel() {
    _dragging = false;
    _dragDir = 0;
    _dragDx = 0;
    _dragBoundaryOnly = false;
    if (mounted && !_busy) {
      _setState(() {
        _incomingPage = null;
        _crossTarget = null;
        _crossData = null;
        _incomingIsBase = false;
      });
    }
  }
}
