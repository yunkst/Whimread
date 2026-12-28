/// 阅读器分页表面（UI 2.0，design/ui-redesign-v4.html · 05 阅读器）
///
/// 职责：
/// - 用 [ReaderPaginator] 把本章切成页并渲染（ParagraphWidget 切片复用，
///   标注染色/长按与滚动模式一致）
/// - 水平三等分点击热区（左 1/3 上一页 / 中 1/3 呼出菜单 / 右 1/3 下一页）；
///   可通过 [ReaderPageView.tapToTurnPages] 关闭点击翻页（滑动仍可用）
/// - 水平拖拽跟手翻页；覆盖/平移/无动画三种翻页方式（滚动模式走旧路径）
/// - 章节边界无缝跨章：预取就绪立即复用同一套翻页动画过渡；未就绪保留
///   当前页 + 轻量加载提示并锁定输入；失败留页可重试；首/末章边界只提示
/// - 页码与发丝进度线；跨章落定回调父层同步当前章/进度/上下文
///
/// 度量一致性问题在这里收口：页面渲染与分页引擎同 style、同 textScaler、
/// 同宽度、同段落 padding，所见即所测。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';
import '../../core/theme/app_typography.dart';
import '../../core/theme/reader_palette.dart';
import '../../models/reader_display_settings.dart';
import '../../models/reader_mark.dart';
import '../../models/reader_page_navigation.dart';
import '../../models/reader_paged_types.dart';
import '../../models/reading_anchor.dart';
import '../../services/reader_pagination/reader_paginator.dart';
import '../paragraph_widget.dart';
import '../../models/paragraph_metrics.dart';

export '../../models/reader_paged_types.dart';

part 'reader_page_types.dart';
part 'reader_page_layout.dart';
part 'reader_page_gestures.dart';
part 'reader_page_render.dart';

/// 分页阅读视图
class ReaderPageView extends StatefulWidget {
  /// 本章原始段落文本（未 trim；内部按缩进设置做展示文本）
  final List<String> rawParagraphs;

  /// Aa 面板设置（排版 + 翻页方式 + 背景 + 点击翻页开关）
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

  /// 页提交回调（入场定位与每次章内翻页落定后）→ 父层写进度
  final ValueChanged<int>? onPageSettled;

  /// 分页排版几何上报（内容尺寸/字体缩放/设置），供上层预取章节预分页
  final ValueChanged<ReaderPageLayoutMetrics>? onLayoutMetricsChanged;

  /// 点击中间区域（呼出/隐藏菜单）
  final VoidCallback? onCenterTap;

  /// 末页再向后翻（旧回调；未提供新边界接口时兼容使用）
  final VoidCallback? onRequestNextChapter;

  /// 首页再向前翻（旧回调；未提供新边界接口时兼容使用）
  final VoidCallback? onRequestPreviousChapter;

  /// 点击左右 1/3 区域是否翻页（false：任意点击只呼出菜单，滑动仍可翻页）；
  /// null 时跟随 [settings.tapToTurnPages]。
  final bool? tapToTurnPages;

  /// 是否存在某个方向的相邻章节（同步判定全书边界，避免末章触发加载）
  final bool Function(int direction)? canRequestChapterBoundary;

  /// 同步探测已预取并预分页的跨章目标页（就绪时立即走翻页动画）
  final ReaderBoundaryTarget? Function(int direction)? peekChapterBoundary;

  /// 跨章目标页异步解析：未就绪/失败重试时调用；返回 null 表示已到全书边界；
  /// 加载失败抛出异常（界面保留当前页并显示轻量重试提示）。
  final Future<ReaderBoundaryTarget?> Function(int direction)?
      resolveChapterBoundary;

  /// 跨章翻页落定（动画完成/无动画硬切后）→ 父层切换当前章/上下文/进度
  final void Function(ReaderBoundaryTarget target, int pageIndex)?
      onChapterBoundarySettled;

  /// 已到全书边界（+1 末章末页继续向后 / -1 首章首页继续向前）
  final ValueChanged<int>? onChapterBoundaryEdge;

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
    this.onLayoutMetricsChanged,
    this.onCenterTap,
    this.onRequestNextChapter,
    this.onRequestPreviousChapter,
    this.tapToTurnPages,
    this.canRequestChapterBoundary,
    this.peekChapterBoundary,
    this.resolveChapterBoundary,
    this.onChapterBoundarySettled,
    this.onChapterBoundaryEdge,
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

/// 跨章目标页解析后的渲染数据。
class _CrossChapterPageData {
  final List<String> display;
  final List<ReaderPageLayout> pages;
  final int pageIndex;

  const _CrossChapterPageData({
    required this.display,
    required this.pages,
    required this.pageIndex,
  });
}

class _ReaderPageViewState extends State<ReaderPageView>
    with SingleTickerProviderStateMixin {
  List<String> _display = const [];
  List<ReaderPageLayout> _pages = const [ReaderPageLayout([])];

  /// 当前活动章节（正常与 widget 同步；跨章落定后可能短暂领先 widget）。
  late String _activeChapterKey;
  late int _activeChapterIndex;
  late List<String> _activeRawParagraphs;

  /// 跨章落定后等待父层重建同步 widget.chapterKey/rawParagraphs。
  bool _widgetSyncPending = false;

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
  int? _incomingPage; // 动画中的章内"另一页"页码
  bool _incomingIsBase = false; // cover 后退：base 在上层滑动，incoming 垫底
  bool _busy = false;

  // 跨章翻页动画中的 incoming 页（下一章首页 / 上一章末页）
  ReaderBoundaryTarget? _crossTarget;
  _CrossChapterPageData? _crossData;
  int _crossDirection = 1;

  // 跨章未就绪：保留当前页 + 轻量加载/失败重试提示，加载期间锁定输入
  bool _boundaryLoading = false;
  bool _boundaryRetryVisible = false;
  int _boundaryDirection = 1;
  int _boundaryRequestToken = 0;

  Size _viewport = Size.zero;
  Size _contentSize = Size.zero;

  /// 供 part 扩展文件安全触发重建（扩展无法直接调用 protected setState）。
  void _setState(VoidCallback fn) => setState(fn);

  // 页面内容缓存：翻页/拖拽帧只动 Transform，不再重建整页文字子树。
  // key = (chapterKey, pageIndex, 选区)；排版/标注/配色变化时整体失效。
  final Map<String, Widget> _pageContentCache = {};

  // 拖拽
  bool _dragging = false;
  double _dragDx = 0;
  int _dragDir = 0; // +1 向左翻下一页，-1 向右翻上一页（首次超过阈值时判定）
  bool _dragBoundaryOnly = false; // 边界未就绪：无跟手预览，松手提交后加载

  @override
  void initState() {
    super.initState();
    _activeChapterKey = widget.chapterKey;
    _activeChapterIndex = widget.chapterIndex;
    _activeRawParagraphs = widget.rawParagraphs;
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
    final bool widgetChapterChanged = widget.chapterKey != old.chapterKey;
    final bool syncedFromInternal =
        widgetChapterChanged && widget.chapterKey == _activeChapterKey;
    final bool externalChapterChange =
        widgetChapterChanged && widget.chapterKey != _activeChapterKey;

    if (externalChapterChange) {
      // 外部切章（目录/书签/滑杆等）：保留旧排版到新正文完成后的帧末重排，
      // 避免 build 期同步量页。
      _widgetSyncPending = false;
      _activeChapterKey = widget.chapterKey;
      _activeChapterIndex = widget.chapterIndex;
      _activeRawParagraphs = widget.rawParagraphs;
      _anchorApplied = false;
      _settlePending = true;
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
    } else if (syncedFromInternal) {
      // 跨章翻页落定后父层同步新的 chapterKey/rawParagraphs：保持内部
      // 已切好的页与布局，不重复重置/重排。
      _widgetSyncPending = false;
      _activeChapterIndex = widget.chapterIndex;
      _activeRawParagraphs = widget.rawParagraphs;
    } else if (!_widgetSyncPending) {
      if (widget.rawParagraphs != old.rawParagraphs) {
        _activeRawParagraphs = widget.rawParagraphs;
      }
      if (widget.chapterIndex != old.chapterIndex) {
        _activeChapterIndex = widget.chapterIndex;
      }
    }

    // 标注/选区/配色变化影响页面内容子树（但不动排版），缓存须失效。
    // identity 比较即可：父层每次 build 传入新 Map/List 实例。
    if (externalChapterChange ||
        !identical(widget.marksByChapter, old.marksByChapter) ||
        widget.activeSelection != old.activeSelection ||
        widget.palette != old.palette ||
        widget.markHighlightColor != old.markHighlightColor ||
        widget.selectionColor != old.selectionColor ||
        !identical(widget.rawParagraphs, old.rawParagraphs)) {
      _invalidatePageCache();
    }
    if (widget.settings.layoutKey != old.settings.layoutKey) {
      // 排版变化：保留当前页，帧末重排并在 _relayout 中保持页首行。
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
    } else if (!externalChapterChange &&
        !_anchorApplied &&
        widget.initialAnchor != old.initialAnchor &&
        widget.initialAnchor?.chapterUrl == _activeChapterKey) {
      // 入场锚点异步晚于首帧到达：排版 key 本身没变，必须显式失效并调度
      // 帧末重排，否则 _requestRelayout 的同 key 守卫会让锚点永远不被应用。
      _incomingPage = null;
      _crossTarget = null;
      _crossData = null;
      _incomingIsBase = false;
      _busy = false;
      _dragging = false;
      _dragDir = 0;
      _dragDx = 0;
      _dragBoundaryOnly = false;
      _turnCtrl.value = 1.0;
      _layoutKey = null;
      _requestRelayout();
    }
  }

  @override
  void dispose() {
    _boundaryRequestToken++;
    widget.controller?._detach(this);
    _turnCtrl.dispose();
    super.dispose();
  }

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
      final bool crossTurning = _crossData != null;
      final bool turning = _incomingPage != null || crossTurning;
      final int dir = crossTurning
          ? _crossDirection
          : (turning ? (_incomingPage! > _page ? 1 : -1) : 1);

      // 页面内容为静态 child：翻页/拖拽帧只重建 Transform/层序/阴影小层，
      // 整页文字子树经缓存复用，不再逐帧 rebuild + layout。
      final Widget base = _currentPageSurface();
      final Widget? incoming = turning
          ? (crossTurning
              ? _crossPageSurface(_crossTarget!, _crossData!)
              : _pageSurface(_incomingPage!))
          : null;

      final bool gestureEnabled = !_busy && !_boundaryLoading;

      return Container(
        color: widget.palette.bgColor,
        child: ClipRect(
          child: Stack(
            children: [
              // 页面区（含留白）承接手势；动画/拖拽帧由 AnimatedBuilder 逐帧
              // 重建变换小层，静态页面内容由闭包捕获，零 rebuild/layout。
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: gestureEnabled ? (d) => _handleTapUp(d) : null,
                  onHorizontalDragStart: gestureEnabled ? _dragStart : null,
                  onHorizontalDragUpdate: gestureEnabled ? _dragMove : null,
                  onHorizontalDragEnd: gestureEnabled ? _dragEnd : null,
                  onHorizontalDragCancel: gestureEnabled ? _dragCancel : null,
                  child: Padding(
                    padding: widget.pageInsets,
                    child: AnimatedBuilder(
                      animation: _turnCtrl,
                      builder: (context, _) {
                        final bool turningNow =
                            _incomingPage != null || _crossData != null;
                        final double raw = _turnCtrl.value;
                        final double turnT = turningNow
                            ? (_dragging
                                ? raw
                                : AppMotion.layerEmphasized.transform(raw))
                            : 1.0;
                        return turningNow
                            ? _turnStage(
                                pageW: pageW,
                                dir: dir,
                                base: base,
                                incoming: incoming!,
                                turnT: turnT,
                              )
                            : base;
                      },
                    ),
                  ),
                ),
              ),
              if (_boundaryLoading || _boundaryRetryVisible)
                _buildBoundaryStatus(),
              _buildProgressOverlay(),
            ],
          ),
        ),
      );
    });
  }
}
