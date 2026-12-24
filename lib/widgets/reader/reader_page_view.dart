/// 阅读器分页表面（UI 2.0，design/ui-redesign-v4.html · 05 阅读器）
///
/// 职责：
/// - 用 [ReaderPaginator] 把本章切成页并渲染（ParagraphWidget 切片复用，
///   标注染色/长按与滚动模式一致）
/// - 三区点击（左 30% 上一页 / 右 30% 下一页 / 中间呼出菜单）
/// - 水平拖拽跟手翻页；覆盖/平移/无动画三种翻页方式（滚动模式走旧路径）
/// - 页码与发丝进度线；章节边界交给父层（[onRequestNextChapter] 等）
///
/// 度量一致性问题在这里收口：页面渲染与分页引擎同 style、同 textScaler、
/// 同宽度、同段落 padding，所见即所测。
library;

import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';
import '../../core/theme/app_typography.dart';
import '../../core/theme/reader_palette.dart';
import '../../models/reader_mark.dart';
import '../../models/reader_display_settings.dart';
import '../../models/reading_anchor.dart';
import '../../services/reader_pagination/reader_paginator.dart';
import '../paragraph_widget.dart';
import 'paragraph_metrics.dart';

/// 程序化翻页控制（锚点恢复 / 目录跳章 / 回退到末页）
class ReaderPageViewController {
  _ReaderPageViewState? _state;

  void _attach(_ReaderPageViewState state) => _state = state;
  void _detach(_ReaderPageViewState state) {
    if (_state == state) _state = null;
  }

  /// 当前页（排版前不可用时为 0）
  int get currentPage => _state?._page ?? 0;

  /// 页数（排版前不可用时为 0）
  int get pageCount => _state?._pages.length ?? 0;

  /// 定位到指定页（无动画，越界收敛到末页）
  void jumpToPage(int page) => _state?._jumpTo(page);

  /// 定位到章内锚点（书签/列表条目跳转；章不匹配或越界时忽略）
  void jumpToAnchor(ReadingAnchor anchor, String chapterUrl) =>
      _state?._jumpToAnchor(anchor, chapterUrl);

  /// 当前页的阅读锚点（写进度用；无内容时 null）
  ReadingAnchor? currentAnchor(String chapterUrl) =>
      _state?._currentAnchor(chapterUrl);
}

/// 分页阅读视图
class ReaderPageView extends StatefulWidget {
  /// 本章原始段落文本（未 trim；内部按缩进设置做展示文本）
  final List<String> rawParagraphs;

  /// Aa 面板设置（排版 + 翻页方式 + 背景）
  final ReaderDisplaySettings settings;

  /// 阅读背景
  final ReaderBackground palette;

  /// 页面四周留白（父层已并入安全区与 chrome 余量）
  final EdgeInsets pageInsets;

  /// 章节缓存键（chapterUrl）
  final String chapterKey;

  /// 入场定位（进入阅读器时恢复锚点；只生效一次且须匹配本章）
  final ReadingAnchor? initialAnchor;

  /// 排版完成回调（换章重排后也触发；父层可据此 jumpToPage 到末页）
  final ValueChanged<int>? onPagesReady;

  /// 页提交回调（入场定位与每次翻页落定后）→ 父层写进度
  final ValueChanged<int>? onPageSettled;

  /// 点击中间区域（呼出/隐藏菜单）
  final VoidCallback? onCenterTap;

  /// 末页再向后翻（父层切下一章）
  final VoidCallback? onRequestNextChapter;

  /// 首页再向前翻（父层切上一章）
  final VoidCallback? onRequestPreviousChapter;

  // ─── UI 2.0 P2 划词（长按选句）───────────────────────────────

  /// 长按选句回调：[charOffset] 为 trim 后段落文本内的字符偏移
  final void Function(
          int paragraphIndex, int charOffset, Offset globalPosition)?
      onSentenceLongPress;

  /// 当前选区（本章内的段落序号 + trim 坐标；null = 无）
  final ({int paragraphIndex, int start, int end})? activeSelection;

  /// 选区高亮背景色（阅读背景 r-sel 色）
  final Color? selectionColor;

  /// 本章划词标注（key = 段落序号；正文划线高亮 + 尾随标记数据源）
  final Map<int, List<ReaderMark>> marksByChapter;

  /// 划线高亮背景色（阅读背景 r-hl 色；null = 不渲染标记）
  final Color? markHighlightColor;

  /// 点击尾随标记图标（打开回看气泡）
  final void Function(ReaderMark mark, Offset globalPosition)? onMarkTap;

  /// 当前章序号 / 章节总数（进度换算）
  final int chapterIndex;
  final int totalChapters;

  final ReaderPageViewController? controller;

  /// 入场锚点已实际应用（供父层消费/清空一次性锚点与决定恢复提示）。
  final VoidCallback? onInitialAnchorApplied;

  const ReaderPageView({
    super.key,
    required this.rawParagraphs,
    required this.settings,
    required this.palette,
    required this.pageInsets,
    required this.chapterKey,
    this.initialAnchor,
    this.onInitialAnchorApplied,
    this.onPagesReady,
    this.onPageSettled,
    this.onCenterTap,
    this.onRequestNextChapter,
    this.onRequestPreviousChapter,
    this.onSentenceLongPress,
    this.activeSelection,
    this.selectionColor,
    this.marksByChapter = const {},
    this.markHighlightColor,
    this.onMarkTap,
    this.chapterIndex = 0,
    this.totalChapters = 1,
    this.controller,
  });

  @override
  State<ReaderPageView> createState() => _ReaderPageViewState();
}

class _ReaderPageViewState extends State<ReaderPageView>
    with SingleTickerProviderStateMixin {
  List<String> _display = const [];
  List<ReaderPageLayout> _pages = const [ReaderPageLayout([])];
  String? _layoutKey;
  String? _lastLayoutChapterKey;
  Size _laidOutContentSize = Size.zero;
  String? _laidOutSettingsKey;
  List<String>? _contentKeySource;
  late String _cachedContentKey;
  bool _relayoutScheduled = false;
  int _page = 0;
  bool _anchorApplied = false;
  // 首次排版落定即视为一次 settle（父层写入场进度/恢复提示）
  bool _settlePending = true;

  // 翻页动画（覆盖 / 平移共用一个控制器；value=完成度 0→1）
  // 翻页动画控制器（initState 显式初始化：late 惰性求值会在 dispose 首访，
  // 对已停用元素查 TickerMode 会抛异常）
  late final AnimationController _turnCtrl;
  int? _incomingPage; // 动画中的"另一页"页码
  bool _incomingIsBase = false; // cover 后退：base 在上层滑动，incoming 垫底
  bool _busy = false;

  // 拖拽
  bool _dragging = false;
  double _dragDx = 0;
  int _dragDir = 0; // +1 向左翻下一页，-1 向右翻上一页（首次超过阈值时判定）

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(this);
    _turnCtrl = AnimationController(
      vsync: this,
      duration: AppMotion.layer,
      value: 1.0,
    );
  }

  @override
  void didUpdateWidget(ReaderPageView old) {
    super.didUpdateWidget(old);
    if (widget.controller != old.controller) {
      old.controller?._detach(this);
      widget.controller?._attach(this);
    }
    if (widget.chapterKey != old.chapterKey) {
      // 换章：保留旧排版到新正文完成后的帧末重排，避免 build 期同步量页。
      _anchorApplied = false;
      _incomingPage = null;
      _busy = false;
      _turnCtrl.value = 1.0;
    } else if (widget.settings.layoutKey != old.settings.layoutKey) {
      // 排版变化：保留当前页，帧末重排并在 _relayout 中保持页首行。
      _incomingPage = null;
      _busy = false;
      _turnCtrl.value = 1.0;
    } else if (!_anchorApplied &&
        widget.initialAnchor != old.initialAnchor &&
        widget.initialAnchor?.chapterUrl == widget.chapterKey) {
      // 入场锚点异步晚于首帧到达：帧末重排以应用锚点。
      _incomingPage = null;
      _busy = false;
      _turnCtrl.value = 1.0;
    }
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    _turnCtrl.dispose();
    super.dispose();
  }

  // ─── 排版（build 内执行；按 key 幂等）──────────────────────────

  Size _viewport = Size.zero;
  Size _contentSize = Size.zero;

  String _contentKey() {
    final paragraphs = widget.rawParagraphs;
    if (!identical(paragraphs, _contentKeySource)) {
      _contentKeySource = paragraphs;
      _cachedContentKey = '${paragraphs.length}:${Object.hashAll(paragraphs)}';
    }
    return _cachedContentKey;
  }

  String _currentLayoutKey() {
    final TextScaler textScaler = MediaQuery.textScalerOf(context);
    return '${widget.chapterKey}|${widget.settings.layoutKey}|'
        '${_contentSize.width.round()}x${_contentSize.height.round()}|'
        '$textScaler|${_contentKey()}';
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
      setState(() {});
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
    final bool sameChapter = _lastLayoutChapterKey == widget.chapterKey;
    // 旧排版的当前页首锚点必须在覆盖 _pages 之前捕获，否则“保持页首行”
    // 会退化成保持页码（字号变化时跳到别的正文位置）。
    final (int, int)? oldPos = sameChapter && _pages.isNotEmpty
        ? ReaderPaginator.positionForPage(_pages, _page)
        : null;
    _lastLayoutChapterKey = widget.chapterKey;
    _layoutKey = key;
    _laidOutContentSize = _contentSize;
    _laidOutSettingsKey = widget.settings.layoutKey;

    _display = [
      for (final String raw in widget.rawParagraphs)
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
        widget.initialAnchor!.chapterUrl == widget.chapterKey &&
        widget.initialAnchor!.paragraphIndex < _display.length) {
      // 入场恢复锚点（只生效一次）
      final anchor = widget.initialAnchor!;
      final int offset =
          (anchor.paragraphRatio * _display[anchor.paragraphIndex].length)
              .round();
      page = ReaderPaginator.pageForPosition(
              _pages, anchor.paragraphIndex, offset) ??
          0;
      _anchorApplied = true;
      anchorJustApplied = true;
    } else if (oldPos != null && _pages.isNotEmpty) {
      // 同章重排：按旧页首的（段号, 段内偏移）在新排版中重新定位。
      page = _nearestPageForPosition(oldPos.$1, oldPos.$2);
    }
    _page = page.clamp(0, _pages.length - 1);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (anchorJustApplied) widget.onInitialAnchorApplied?.call();
      widget.onPagesReady?.call(_pages.length);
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
    final double ratio = text.isEmpty ? 0 : pos.$2 / text.length;
    return ReadingAnchor(
      chapterUrl: chapterUrl,
      paragraphIndex: pos.$1,
      paragraphRatio: ratio.clamp(0.0, 1.0),
    );
  }

  void _jumpTo(int page) {
    if (_busy) return;
    final int target = page.clamp(0, _pages.length - 1);
    setState(() {
      _incomingPage = null;
      _page = target;
    });
    _fireSettled();
  }

  /// 定位到含章内锚点的页（书签·笔记列表跳转用）
  void _jumpToAnchor(ReadingAnchor anchor, String chapterUrl) {
    if (anchor.chapterUrl != chapterUrl ||
        anchor.paragraphIndex < 0 ||
        anchor.paragraphIndex >= _display.length) {
      return;
    }
    final int offset =
        (anchor.paragraphRatio * _display[anchor.paragraphIndex].length)
            .round();
    final int? page =
        ReaderPaginator.pageForPosition(_pages, anchor.paragraphIndex, offset);
    if (page != null) _jumpTo(page);
  }

  // ─── 翻页 ─────────────────────────────────────────────────────

  void _go(int delta) {
    if (_busy || _dragging) return;
    final int target = _page + delta;
    if (target < 0) {
      widget.onRequestPreviousChapter?.call();
      return;
    }
    if (target > _pages.length - 1) {
      widget.onRequestNextChapter?.call();
      return;
    }
    _animateTo(target, delta);
  }

  void _animateTo(int target, int delta) {
    final mode = widget.settings.pageMode;
    if (mode == ReaderPageMode.none || delta == 0) {
      setState(() => _page = target);
      _fireSettled();
      return;
    }
    setState(() {
      _incomingPage = target;
      _incomingIsBase = false;
      _busy = true;
    });
    _turnCtrl.forward(from: 0.0);
    _onTurnCompleted(() {
      setState(() {
        _page = target;
        _incomingPage = null;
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

  // ─── 手势 ─────────────────────────────────────────────────────

  void _handleTapUp(TapUpDetails details, double width) {
    if (_busy || _dragging) return;
    final double fx = details.localPosition.dx / (width == 0 ? 1 : width);
    if (fx < 0.3) {
      _go(-1);
    } else if (fx > 0.7) {
      _go(1);
    } else {
      widget.onCenterTap?.call();
    }
  }

  void _dragStart(DragStartDetails d) {
    if (_busy || widget.settings.pageMode == ReaderPageMode.none) return;
    _dragging = true;
    _dragDx = 0;
    _dragDir = 0;
  }

  void _dragMove(DragUpdateDetails d) {
    if (!_dragging || _busy) return;
    _dragDx += d.delta.dx;
    if (_dragDir == 0 && _dragDx.abs() > 12) {
      final int dir = _dragDx < 0 ? 1 : -1;
      final int target = _page + dir;
      // 章节边界不做跟手预览（松手时回调请求切章）
      if (target < 0 || target > _pages.length - 1) return;
      setState(() {
        _dragDir = dir;
        _incomingPage = target;
        _incomingIsBase =
            dir < 0 && widget.settings.pageMode == ReaderPageMode.cover;
      });
    }
    if (_dragDir != 0) setState(() {});
  }

  void _dragEnd(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    final int dir = _dragDir;
    if (dir == 0 || _incomingPage == null || _busy) {
      _dragDx = 0;
      if (mounted) setState(() => _incomingPage = null);
      return;
    }
    final double pageW = _contentSize.width == 0 ? 1 : _contentSize.width;
    final double progress = (_dragDx.abs() / pageW).clamp(0.0, 1.0);
    final bool fast = d.velocity.pixelsPerSecond.dx.abs() > 500;
    final bool commit = fast || progress > 0.25;
    final int target = _incomingPage!;
    _dragDx = 0;

    if (commit) {
      setState(() => _busy = true);
      // 从拖拽进度续播到完成（拖拽进度即动画完成度）
      _turnCtrl.value = progress;
      _onTurnCompleted(() {
        setState(() {
          _page = target;
          _incomingPage = null;
          _incomingIsBase = false;
          _busy = false;
        });
        _fireSettled();
      });
      _turnCtrl.forward();
    } else {
      // 弹回：从当前拖拽进度倒放回 0（dismissed = 完全复位）
      setState(() {
        _busy = true;
        _turnCtrl.value = progress;
      });
      _onTurnDismissed(() {
        setState(() {
          _incomingPage = null;
          _incomingIsBase = false;
          _busy = false;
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
    if (mounted && !_busy) setState(() => _incomingPage = null);
  }

  // ─── 渲染 ─────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      _viewport = constraints.biggest;
      // 分页度量宽度 = 页面区宽 − 页边距 − 段落容器左右 padding，
      // 与渲染侧 ParagraphWidget 的实际文本宽度逐像素一致（少扣会溢出）。
      _contentSize = Size(
        (_viewport.width -
                widget.pageInsets.horizontal -
                ParagraphMetrics.containerPaddingH * 2)
            .clamp(1.0, double.infinity),
        (_viewport.height - widget.pageInsets.vertical)
            .clamp(1.0, double.infinity),
      );
      _requestRelayout();
      if (_pages.isEmpty) _pages = const [ReaderPageLayout([])];

      final double pageW = _viewport.width - widget.pageInsets.horizontal;
      final bool turning = _incomingPage != null;
      final double turnT = turning
          ? (_dragging
              ? (_dragDx.abs() / (pageW == 0 ? 1 : pageW)).clamp(0.0, 1.0)
              : CurvedAnimation(
                  parent: _turnCtrl,
                  curve: AppMotion.layerEmphasized,
                ).value)
          : 1.0;
      final int dir = turning ? (_incomingPage! > _page ? 1 : -1) : 1;

      final Widget base = Positioned.fill(
        child: _pageLayer(
          pageIndex: _page,
          isBase: true,
          turning: turning,
          turnT: turnT,
          dir: dir,
          pageW: pageW,
        ),
      );
      final Widget? incoming = turning
          ? Positioned.fill(
              child: _pageLayer(
                pageIndex: _incomingPage!,
                isBase: false,
                turning: true,
                turnT: turnT,
                dir: dir,
                pageW: pageW,
              ),
            )
          : null;

      // 层序：cover 后退时 base 在上（向右滑出让出垫底的上一页）
      final List<Widget> stageChildren = (turning && _incomingIsBase)
          ? [incoming!, base]
          : [base, if (incoming != null) incoming];

      return Container(
        color: widget.palette.bgColor,
        child: ClipRect(
          child: Stack(
            children: [
              // 页面区（含留白）承接手势
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => _handleTapUp(d, pageW),
                  onHorizontalDragStart: _dragStart,
                  onHorizontalDragUpdate: _dragMove,
                  onHorizontalDragEnd: _dragEnd,
                  onHorizontalDragCancel: _dragCancel,
                  child: Padding(
                    padding: widget.pageInsets,
                    child: ClipRect(
                      child: Stack(children: stageChildren),
                    ),
                  ),
                ),
              ),
              _buildProgressOverlay(),
            ],
          ),
        ),
      );
    });
  }

  /// 单页层变换（transform 只在翻页进行中生效）：
  /// - cover 下一页：incoming 在上层 x: +W→0 带左缘投影；base 静止
  /// - cover 上一页（_incomingIsBase）：base 在上层 x: 0→+W；incoming 垫底
  /// - slide：incoming x: ±W→0；base x: 0→∓W
  Widget _pageLayer({
    required int pageIndex,
    required bool isBase,
    required bool turning,
    required double turnT,
    required int dir,
    required double pageW,
  }) {
    final mode = widget.settings.pageMode;
    double dx = 0;
    bool showShadow = false;
    if (turning && turnT < 1.0) {
      if (mode == ReaderPageMode.cover) {
        if (isBase) {
          if (_incomingIsBase) dx = pageW * turnT;
        } else {
          dx = pageW * (1 - turnT);
          showShadow = true;
        }
      } else if (mode == ReaderPageMode.slide) {
        if (isBase) {
          dx = -dir * pageW * turnT;
        } else {
          dx = dir * pageW * (1 - turnT);
        }
      }
    }

    // 页边距由外层 GestureDetector 下的 Padding(pageInsets) 统一应用；
    // 这里不能再 Padding 一次（此前双重应用导致实际内容区比 _contentSize
    // 小一圈，每页底部文字被 ClipRect 裁掉）。
    Widget layer = Container(
      color: widget.palette.bgColor,
      child: _buildPageContent(pageIndex),
    );

    if (dx != 0) {
      layer = Transform.translate(offset: Offset(dx, 0), child: layer);
    }
    if (showShadow) {
      layer = DecoratedBox(
        decoration: BoxDecoration(
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28 * (1 - turnT)),
              blurRadius: 24,
            ),
          ],
        ),
        child: layer,
      );
    }
    return layer;
  }

  Widget _buildPageContent(int pageIndex) {
    final ReaderPageLayout page = _pages[pageIndex.clamp(0, _pages.length - 1)];
    final TextStyle style =
        ParagraphMetrics.pageBodyStyle(settings: widget.settings);
    final TextAlign align = widget.settings.align.textAlign;
    final double fontSize = widget.settings.fontSize;
    final List<Widget> children = <Widget>[];
    for (final ReaderPageSlice slice in page.slices) {
      final ({int start, int end})? sliceSelection = (widget.activeSelection !=
                  null &&
              widget.activeSelection!.paragraphIndex == slice.paragraphIndex)
          ? (
              start: widget.activeSelection!.start,
              end: widget.activeSelection!.end,
            )
          : null;
      children.add(ParagraphWidget(
        key: ValueKey(
            'pp_${widget.chapterKey}_${slice.paragraphIndex}_${slice.start}'),
        paragraph: _display[slice.paragraphIndex],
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
        marks:
            widget.marksByChapter[slice.paragraphIndex] ?? const <ReaderMark>[],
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
        : (widget.chapterIndex +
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
                    '${widget.chapterIndex + 1} / ${widget.totalChapters} 章',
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
