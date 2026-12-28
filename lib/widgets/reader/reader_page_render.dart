part of 'reader_page_view.dart';

extension _ReaderPageViewRender on _ReaderPageViewState {
  /// 跨章加载中 / 加载失败重试的轻量提示（保留当前页画面）。
  Widget _buildBoundaryStatus() {
    final ReaderBackground palette = widget.palette;
    final bool loading = _boundaryLoading;
    final String text = loading
        ? (_boundaryDirection > 0 ? '正在加载下一章…' : '正在加载上一章…')
        : (_boundaryDirection > 0 ? '下一章加载失败，点击重试' : '上一章加载失败，点击重试');
    final Widget chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: palette.barColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: palette.lineColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading) ...[
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: palette.inkDimColor,
              ),
            ),
            const SizedBox(width: 8),
          ],
          Text(
            text,
            style: TextStyle(fontSize: 12.5, color: palette.inkColor),
          ),
        ],
      ),
    );
    return Positioned(
      left: 0,
      right: 0,
      bottom: 52,
      child: Center(
        child: loading
            ? IgnorePointer(child: chip)
            : Material(
                color: Colors.transparent,
                child: InkWell(
                  key: const ValueKey('reader_boundary_retry'),
                  borderRadius: BorderRadius.circular(20),
                  onTap: _retryBoundary,
                  child: chip,
                ),
              ),
      ),
    );
  }

  /// 翻页进行中的舞台：按当前动画值（拖拽=原始进度，续播=曲线值）计算
  /// 每层 Transform 与阴影。build 只发生在这里，页面层保持不变。
  Widget _turnStage({
    required double pageW,
    required int dir,
    required Widget base,
    required Widget incoming,
    required double turnT,
  }) {
    final bool coverBack = _incomingIsBase;

    final Widget baseLayer =
        _applyTurn(base, isBase: true, turnT: turnT, dir: dir, pageW: pageW);
    final Widget incomingLayer = _applyTurn(incoming,
        isBase: false, turnT: turnT, dir: dir, pageW: pageW);

    return ClipRect(
      child: Stack(
        children:
            coverBack ? [incomingLayer, baseLayer] : [baseLayer, incomingLayer],
      ),
    );
  }

  /// 给静态页面层套上当前帧的位移与阴影（只在翻页中生效）。
  Widget _applyTurn(
    Widget child, {
    required bool isBase,
    required double turnT,
    required int dir,
    required double pageW,
  }) {
    final mode = widget.settings.pageTurnAnimation;
    double dx = 0;
    double shadowAlpha = 0;
    if (turnT < 1.0) {
      if (mode == ReaderPageTurnAnimation.cover) {
        if (isBase) {
          if (_incomingIsBase) dx = pageW * turnT;
        } else {
          dx = pageW * (1 - turnT);
          shadowAlpha = 0.28 * (1 - turnT);
        }
      } else if (mode == ReaderPageTurnAnimation.slide) {
        if (isBase) {
          dx = -dir * pageW * turnT;
        } else {
          dx = dir * pageW * (1 - turnT);
        }
      }
    }

    Widget layer = child;
    // 静态渐变条模拟页缘投影：每帧变参的 BoxShadow blur 是光栅线程最贵
    // 的操作之一（Impeller 下尤甚），渐变只动 opacity，成本可忽略。
    if (shadowAlpha > 0) {
      layer = Stack(
        fit: StackFit.expand,
        children: [
          layer,
          Align(
            alignment: Alignment.centerLeft,
            child: IgnorePointer(
              child: Opacity(
                opacity: shadowAlpha.clamp(0.0, 1.0),
                child: const SizedBox(
                  width: 18,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [
                          Color(0x66000000),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    if (dx != 0) {
      layer = Transform.translate(offset: Offset(dx, 0), child: layer);
    }
    return layer;
  }

  /// 当前活动章单页表面（静态）：命中缓存则直接复用既有子树。
  Widget _currentPageSurface() {
    final bool useWidgetAnnotations = !_widgetSyncPending;
    return _pageSurfaceFor(
      chapterKey: _activeChapterKey,
      display: _display,
      pages: _pages,
      pageIndex: _page,
      marks: useWidgetAnnotations ? widget.marksByChapter : const {},
      selection: useWidgetAnnotations ? widget.activeSelection : null,
    );
  }

  /// 章内 incoming 页表面（同一活动章）。
  Widget _pageSurface(int pageIndex) {
    final bool useWidgetAnnotations = !_widgetSyncPending;
    return _pageSurfaceFor(
      chapterKey: _activeChapterKey,
      display: _display,
      pages: _pages,
      pageIndex: pageIndex,
      marks: useWidgetAnnotations ? widget.marksByChapter : const {},
      selection: useWidgetAnnotations ? widget.activeSelection : null,
    );
  }

  /// 跨章 incoming 页表面（目标章预分页数据；不套当前章标注/选区）。
  Widget _crossPageSurface(
    ReaderBoundaryTarget target,
    _CrossChapterPageData data,
  ) {
    return _pageSurfaceFor(
      chapterKey: target.chapterKey,
      display: data.display,
      pages: data.pages,
      pageIndex: data.pageIndex,
      marks: const {},
      selection: null,
    );
  }

  Widget _pageSurfaceFor({
    required String chapterKey,
    required List<String> display,
    required List<ReaderPageLayout> pages,
    required int pageIndex,
    required Map<int, List<ReaderMark>> marks,
    required ({int paragraphIndex, int start, int end})? selection,
  }) {
    final int index = pageIndex.clamp(0, pages.length - 1);
    return Container(
      color: widget.palette.bgColor,
      child: _cachedPageContent(
        chapterKey: chapterKey,
        display: display,
        pages: pages,
        pageIndex: index,
        marks: marks,
        selection: selection,
      ),
    );
  }

  /// 页面内容缓存。排版/章节/选区/标注变化时失效（_invalidatePageCache），
  /// 命中时同一页返回同一 Widget 实例 → Element 树直接复用，拖拽帧不做
  /// 任何 ParagraphWidget 构造与文本 layout。
  Widget _cachedPageContent({
    required String chapterKey,
    required List<String> display,
    required List<ReaderPageLayout> pages,
    required int pageIndex,
    required Map<int, List<ReaderMark>> marks,
    required ({int paragraphIndex, int start, int end})? selection,
  }) {
    final String key = _pageCacheKey(chapterKey, pageIndex, selection);
    final cached = _pageContentCache[key];
    if (cached != null) return cached;
    final widget_ = _buildPageContent(
      chapterKey: chapterKey,
      display: display,
      pages: pages,
      pageIndex: pageIndex,
      marks: marks,
      selection: selection,
    );
    if (_pageContentCache.length > 8) _pageContentCache.clear();
    _pageContentCache[key] = widget_;
    return widget_;
  }

  String _pageCacheKey(
    String chapterKey,
    int pageIndex,
    ({int paragraphIndex, int start, int end})? selection,
  ) =>
      '$chapterKey|$pageIndex|${selection == null ? '' : '${selection.paragraphIndex}_${selection.start}_${selection.end}'}';

  void _invalidatePageCache() {
    _pageContentCache.clear();
  }

  Widget _buildPageContent({
    required String chapterKey,
    required List<String> display,
    required List<ReaderPageLayout> pages,
    required int pageIndex,
    required Map<int, List<ReaderMark>> marks,
    required ({int paragraphIndex, int start, int end})? selection,
  }) {
    final ReaderPageLayout page = pages[pageIndex.clamp(0, pages.length - 1)];
    final TextStyle style =
        ParagraphMetrics.pageBodyStyle(settings: widget.settings);
    final TextAlign align = widget.settings.align.textAlign;
    final double fontSize = widget.settings.fontSize;
    final List<Widget> children = <Widget>[];
    for (final ReaderPageSlice slice in page.slices) {
      if (slice.paragraphIndex < 0 || slice.paragraphIndex >= display.length) {
        continue;
      }
      final ({int start, int end})? sliceSelection = (selection != null &&
              selection.paragraphIndex == slice.paragraphIndex)
          ? (start: selection.start, end: selection.end)
          : null;
      children.add(ParagraphWidget(
        key:
            ValueKey('pp_${chapterKey}_${slice.paragraphIndex}_${slice.start}'),
        paragraph: display[slice.paragraphIndex],
        index: slice.paragraphIndex,
        fontSize: fontSize,
        isEditMode: false,
        trimText: false,
        sliceStart: slice.start,
        sliceEnd: slice.end,
        styleOverride: style,
        textAlign: align,
        textColorOverride: widget.palette.inkColor,
        onLongPressAt: widget.onSentenceLongPress == null
            ? null
            : (offset, pos) =>
                widget.onSentenceLongPress!(slice.paragraphIndex, offset, pos),
        selection: sliceSelection,
        selectionColor: widget.selectionColor,
        marks: marks[slice.paragraphIndex] ?? const <ReaderMark>[],
        markHighlightColor: widget.markHighlightColor,
        onMarkTap: widget.onMarkTap,
      ));
    }
    if (children.isEmpty) children.add(const SizedBox.shrink());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.max,
      children: children,
    );
  }

  /// 底部页码 + 发丝进度线（IgnorePointer，压在页面区之外的下缘）
  Widget _buildProgressOverlay() {
    final ReaderBackground palette = widget.palette;
    final double chapterFraction = widget.totalChapters <= 0
        ? 0
        : (_activeChapterIndex +
                (_pages.isEmpty ? 0 : (_page + 1) / _pages.length)) /
            widget.totalChapters;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                bottom: 6,
                top: 4,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${_activeChapterIndex + 1} / ${widget.totalChapters} 章',
                    style: AppTypography.caption
                        .copyWith(color: palette.inkDimColor, fontSize: 10.5),
                  ),
                  Text(
                    '${_page + 1} / ${_pages.length} 页',
                    style: AppTypography.caption
                        .copyWith(color: palette.inkDimColor, fontSize: 10.5),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 2,
              child: Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: chapterFraction.clamp(0.0, 1.0),
                  child: Container(
                      color: palette.inkColor.withValues(alpha: 0.22)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
