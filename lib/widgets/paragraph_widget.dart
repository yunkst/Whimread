import 'dart:async';

import 'package:flutter/material.dart';
import '../core/theme/app_typography.dart';
import 'reader/paragraph_metrics.dart';

class ParagraphWidget extends StatefulWidget {
  final String paragraph;
  final int index;
  final double fontSize;
  final double textBrightness;
  final bool isEditMode;
  final ValueChanged<String>? onContentChanged;

  /// 该段落是否已有标注（显示标记）
  final bool hasAnnotation;

  /// 阅读模式下长按段落回调（添加/编辑标注）
  final VoidCallback? onLongPress;

  /// 阅读模式下：若非空，表示 agent 重写后此段落有新文本待揭示。
  ///
  /// 行为契约：
  /// - 首次构建（滚动进入视口）即启动：旧文本（[paragraph]）淡出 180ms → 切换到
  ///   [revealNewText] 并以打字机（每 ~16ms 增 1 字符，总时长 ≤ 1000ms）逐字呈现。
  /// - 动画进行中不被重建打断（父层在播完前持续传入同一组占位/目标）；
  ///   播完后父层撤销登记（revealNewText 置 null），段落静态显示新文本。
  /// - [revealNewText] 在动画播完后变为新目标（agent 又改了这段）→ 重新播放。
  /// - 动画播完调用一次 [onRevealComplete]，父层据此撤销该段的揭示登记。
  final String? revealNewText;

  /// 揭示动画播完回调（revealedText 为实际播放的新文本，供父层与登记比对）
  final void Function(int index, String revealedText)? onRevealComplete;

  // ─── UI 2.0 分页模式扩展（滚动模式全部走默认值，行为不变）───────

  /// 展示文本区间起点（[paragraph] 的字符偏移；null = 整段）。
  /// 与分页引擎 ReaderPaginator 的切片坐标同源。
  final int? sliceStart;

  /// 展示文本区间终点（不含；null = 到段尾）
  final int? sliceEnd;

  /// 分页正文样式（Aa 面板参数；null = 滚动模式默认 bodyStyle）
  final TextStyle? styleOverride;

  /// 分页对齐（跨页切片两端对齐；null = 默认 start）
  final TextAlign? textAlign;

  /// 是否剥掉段首尾空白。滚动模式 true（现状）；分页模式传 false——
  /// 分页展示文本已含补足的段首缩进，trim 会把它剥掉。
  final bool trimText;

  /// 正文颜色覆盖（阅读背景墨色；null = 跟随主题 + textBrightness）
  final Color? textColorOverride;

  // ─── UI 2.0 P2 划词扩展（滚动/分页共用同一坐标口径）────────────

  /// 划词选区：trim 后段落文本内的 [start, end) 偏移（null = 无选区）。
  /// trim 坐标是存储口径（reader_marks.selStart/selEnd），本组件内部
  /// 负责与 slice/trimText 渲染坐标互转。
  final ({int start, int end})? selection;

  /// 选区高亮背景色（随阅读背景取色；selection 非空时必须提供）
  final Color? selectionColor;

  /// 长按选句回调：[charOffset] 为 trim 后段落文本内的字符偏移
  /// （TextPainter 换算收口在本组件），[globalPosition] 供菜单定位。
  /// 非空时替代 [onLongPress]；揭示动画期间不触发。
  final void Function(int charOffset, Offset globalPosition)? onLongPressAt;

  const ParagraphWidget({
    super.key,
    required this.paragraph,
    required this.index,
    required this.fontSize,
    this.textBrightness = 1.0,
    required this.isEditMode,
    this.onContentChanged,
    this.hasAnnotation = false,
    this.onLongPress,
    this.revealNewText,
    this.onRevealComplete,
    this.sliceStart,
    this.sliceEnd,
    this.styleOverride,
    this.textAlign,
    this.trimText = true,
    this.textColorOverride,
    this.selection,
    this.selectionColor,
    this.onLongPressAt,
  });

  /// 实际渲染的文本：trim 语义 + 切片截取（与分页引擎坐标同源）
  String get _renderText {
    final String base = trimText ? paragraph.trim() : paragraph;
    final int? s = sliceStart;
    final int? e = sliceEnd;
    if (s == null && e == null) return base;
    final int start = (s ?? 0).clamp(0, base.length);
    final int end = (e ?? base.length).clamp(0, base.length);
    if (start <= 0 && end >= base.length) return base;
    return base.substring(start, end);
  }

  /// 原文（trimText=false 时含分页补足的段首缩进）相对 trim 后文本的
  /// 前导偏移：原文坐标 ↔ trim 坐标互转用
  int get _leadingOffset =>
      trimText ? 0 : paragraph.length - paragraph.trimLeft().length;

  /// 实际生效的正文样式（分页样式优先，滚动回落 bodyStyle）
  TextStyle get _effectiveStyle =>
      styleOverride ?? ParagraphMetrics.bodyStyle(fontSize);

  @override
  State<ParagraphWidget> createState() => _ParagraphWidgetState();
}

class _ParagraphWidgetState extends State<ParagraphWidget>
    with SingleTickerProviderStateMixin {
  /// 编辑控制器：懒创建——阅读模式从不编辑，旧实现每段都 new 一个
  /// controller（滚动中每个新上屏段落一次分配 + 全文拷贝），纯浪费
  TextEditingController? _controller;

  TextEditingController get _editableController =>
      _controller ??= TextEditingController(text: widget.paragraph);

  AnimationController? _fadeController;
  Timer? _typingTimer;
  String _displayedNew = '';
  bool _hasStartedReveal = false;

  /// 当前这轮动画是否已播完（播完后允许以新目标重启动画）
  bool _revealFinished = false;

  /// 本轮动画实际播放的新文本（fade 完成后锁定，不随 revealNewText 中途变化）
  String _activeRevealText = '';

  /// 动画启动时缓存的旧文本——父组件中途重建（被后续 agent 更新触发）
  /// 时避免 fade 阶段读到错误的"旧文本"（应为 newText）。
  String? _fadingOutOldText;

  @override
  void initState() {
    super.initState();
    _maybeStartReveal();
  }

  // ─── P2 划词：选区渲染坐标 + 长按落点换算 ─────────────────────

  /// 划词选区（trim 坐标）→ 渲染文本坐标；与渲染区间无交集返回 null
  ({int start, int end})? get _renderSelection {
    final sel = widget.selection;
    if (sel == null || widget.selectionColor == null) return null;
    final String render = widget._renderText;
    final int s = (sel.start + widget._leadingOffset - (widget.sliceStart ?? 0))
        .clamp(0, render.length);
    final int e = (sel.end + widget._leadingOffset - (widget.sliceStart ?? 0))
        .clamp(0, render.length);
    if (e <= s) return null;
    return (start: s, end: e);
  }

  /// 长按落点（相对段落容器的局部坐标）→ trim 坐标字符偏移。
  /// TextPainter 与渲染 Text 同 style/textScaler/宽度，所见即所测。
  int _charOffsetAt(Offset localPosition, double boxWidth) {
    final String render = widget._renderText;
    final tp = TextPainter(
      text: TextSpan(text: render, style: widget._effectiveStyle),
      textDirection: TextDirection.ltr,
      textAlign: widget.textAlign ?? TextAlign.start,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(
        maxWidth: (boxWidth - ParagraphMetrics.containerPaddingH * 2)
            .clamp(1.0, double.infinity),
      );
    final int raw = tp
        .getPositionForOffset(localPosition -
            const Offset(ParagraphMetrics.containerPaddingH,
                ParagraphMetrics.containerPaddingV))
        .offset;
    tp.dispose();
    final int inRender = raw.clamp(0, render.length);
    return (inRender + (widget.sliceStart ?? 0) - widget._leadingOffset)
        .clamp(0, widget.paragraph.trim().length);
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    if (widget.isEditMode) return;
    // 揭示动画中的文本与 paragraph 不同步，不支持选句
    final reveal = widget.revealNewText;
    if (reveal != null && _hasStartedReveal) return;
    final rb = context.findRenderObject();
    if (rb is! RenderBox || !rb.hasSize) return;
    widget.onLongPressAt?.call(
      _charOffsetAt(details.localPosition, rb.size.width),
      details.globalPosition,
    );
  }

  @override
  void didUpdateWidget(ParagraphWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 编辑器路径：程序更新不应覆盖用户输入（保留原有逻辑）
    if (widget.isEditMode) {
      if (oldWidget.paragraph != widget.paragraph &&
          _editableController.text != widget.paragraph) {
        _editableController.value = TextEditingValue(
          text: widget.paragraph,
          selection:
              TextSelection.collapsed(offset: widget.paragraph.length),
        );
      }
      return;
    }
    // 阅读路径：revealNewText 新出现且尚未启动过动画 → 启动
    final newReveal = widget.revealNewText;
    final oldReveal = oldWidget.revealNewText;
    if (newReveal != null && newReveal != widget.paragraph) {
      if (oldReveal != newReveal || !_hasStartedReveal) {
        _maybeStartReveal();
      }
    }
  }

  void _maybeStartReveal() {
    final reveal = widget.revealNewText;
    if (reveal == null || reveal.isEmpty || reveal == widget.paragraph) return;
    // 动画进行中不打断（父层在播完前会持续传同一组值）
    if (_hasStartedReveal && !_revealFinished) return;
    // 同一目标已播完且父层尚未撤销登记：不重放
    if (_revealFinished && _activeRevealText == reveal) return;
    _hasStartedReveal = true;
    _revealFinished = false;
    _activeRevealText = reveal;
    _fadingOutOldText = widget.paragraph;

    _displayedNew = '';
    _fadeController?.dispose();
    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _fadeController!.addStatusListener(_onFadeStatus);
    _fadeController!.forward();
  }

  void _onFadeStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    final reveal = _activeRevealText;
    if (reveal.isEmpty) {
      _revealFinished = true;
      widget.onRevealComplete?.call(widget.index, reveal);
      return;
    }
    // 启动打字机：总时长 ≤ 1000ms，按字符数算每 tick 多少字符
    // 立刻把 _displayedNew 推进一格，避免 fade 完成后到首帧之间的空白闪。
    const totalBudgetMs = 1000;
    const tickMs = 16;
    final totalTicks = totalBudgetMs ~/ tickMs; // ~62 ticks
    final charsPerTick = (reveal.length / totalTicks).ceil().clamp(1, 32);
    var typed = charsPerTick.clamp(1, reveal.length);
    setState(() => _displayedNew = reveal.substring(0, typed));

    _typingTimer?.cancel();
    _typingTimer = Timer.periodic(const Duration(milliseconds: tickMs), (t) {
      if (typed >= reveal.length) {
        t.cancel();
        if (mounted) setState(() => _displayedNew = reveal);
        // 播完通知父层撤销登记（父层据此让段落回到静态新文本）
        _revealFinished = true;
        widget.onRevealComplete?.call(widget.index, reveal);
        return;
      }
      typed = (typed + charsPerTick).clamp(0, reveal.length);
      if (mounted) setState(() => _displayedNew = reveal.substring(0, typed));
    });
  }

  @override
  void dispose() {
    _typingTimer?.cancel();
    _fadeController?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _buildTextWidget();
  }

  Widget _buildTextWidget() {
    if (widget.isEditMode) {
      return _buildEditableText();
    }
    return _buildReadableText();
  }

  Widget _buildEditableText() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6.0, horizontal: 8.0),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.1),
        border: Border.all(
            color:
                Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.3),
            width: 1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: TextField(
        controller: _editableController,
        onChanged: widget.onContentChanged,
        decoration: const InputDecoration(
          border: InputBorder.none,
          contentPadding: EdgeInsets.zero,
        ),
        style: AppTypography.bodyProse.copyWith(
          fontSize: widget.fontSize,
          color: Theme.of(context).textTheme.bodyLarge?.color,
        ),
        maxLines: null,
      ),
    );
  }

  Widget _buildReadableText() {
    final theme = Theme.of(context);
    final Color effectiveColor;
    if (widget.textColorOverride != null) {
      // 阅读背景墨色：分页模式直接指定，不再叠 textBrightness
      effectiveColor = widget.textColorOverride!;
    } else {
      final baseColor =
          theme.textTheme.bodyLarge?.color ?? theme.colorScheme.onSurface;
      effectiveColor = baseColor.withValues(alpha: widget.textBrightness);
    }
    final hasAnnotation = widget.hasAnnotation;

    final reveal = widget.revealNewText;
    final isRevealing = reveal != null && _hasStartedReveal;

    // 快路径：无揭示动画且无标注且无划词选区 → 单 Text 直出。Text.rich +
    // WidgetSpan 嵌套只为承载揭示动画子文本与标注图标，却让每个段落多排
    // 一整遍文本，是滚动/拼接帧的主要排版开销。结构与测高器
    // （ChapterBlockMeasurer）严格同构：body 样式 + 容器 padding。
    if (!isRevealing && !hasAnnotation && _renderSelection == null) {
      return GestureDetector(
        // opaque：长按段落右侧空白区也要能触发选句（句边界取不到有效句
        // 时回调方自行忽略）
        behavior: HitTestBehavior.opaque,
        onLongPressStart: widget.onLongPressAt != null
            ? _handleLongPressStart
            : null,
        onLongPress: widget.onLongPressAt == null ? widget.onLongPress : null,
        child: Container(
          padding: const EdgeInsets.symmetric(
            vertical: ParagraphMetrics.containerPaddingV,
            horizontal: ParagraphMetrics.containerPaddingH,
          ),
          child: Text(
            widget._renderText,
            style: widget._effectiveStyle
                .copyWith(color: effectiveColor),
            textAlign: widget.textAlign,
          ),
        ),
      );
    }

    // 揭示动画期间：fadeOut<1 显示旧文本（淡出）；fadeOut≥1 显示新文本（打字机增长）。
    // 非揭示期间：直接显示 paragraph。
    Widget textChild;
    double textOpacity = 1.0;
    if (isRevealing && _fadeController != null) {
      textChild = AnimatedBuilder(
        animation: _fadeController!,
        builder: (context, _) {
          final fadeOut = _fadeController!.value;
          if (fadeOut < 1.0) {
            return Text(
              _fadingOutOldText ?? widget._renderText,
              style: ParagraphMetrics.bodyStyle(widget.fontSize)
                  .copyWith(color: effectiveColor),
            );
          }
          return Text(
            _displayedNew,
            style: widget._effectiveStyle
                .copyWith(color: effectiveColor),
          );
        },
      );
      textOpacity = (1.0 - (_fadeController!.value)).clamp(0.0, 1.0);
    } else if (isRevealing) {
      // 极少发生的瞬态：fadeController 已 dispose 但仍在揭示态 → 直接显示打字机当前字符
      textChild = Text(
        _displayedNew,
        style: widget._effectiveStyle
            .copyWith(color: effectiveColor),
      );
    } else {
      final sel = _renderSelection;
      if (sel != null) {
        // 划词选区：三段 span，选中段加高亮背景（Text.rich 无圆角，近似设计）
        final String render = widget._renderText;
        textChild = Text.rich(
          TextSpan(
            style: widget._effectiveStyle.copyWith(color: effectiveColor),
            children: [
              if (sel.start > 0)
                TextSpan(text: render.substring(0, sel.start)),
              TextSpan(
                text: render.substring(sel.start, sel.end),
                style: TextStyle(backgroundColor: widget.selectionColor),
              ),
              if (sel.end < render.length)
                TextSpan(text: render.substring(sel.end)),
            ],
          ),
          textAlign: widget.textAlign,
        );
      } else {
        textChild = Text(
          widget._renderText,
          style: widget._effectiveStyle
              .copyWith(color: effectiveColor),
          textAlign: widget.textAlign,
        );
      }
    }

    final paragraphWidget = Text.rich(
      TextSpan(
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: textChild,
          ),
          if (hasAnnotation)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(left: 4.0),
                child: Icon(
                  Icons.edit_note,
                  size: widget.fontSize,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPressStart: widget.onLongPressAt != null
              ? _handleLongPressStart
              : null,
          onLongPress: widget.onLongPressAt == null ? widget.onLongPress : null,
          child: Container(
            padding: const EdgeInsets.symmetric(
              vertical: ParagraphMetrics.containerPaddingV,
              horizontal: ParagraphMetrics.containerPaddingH,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              color: hasAnnotation
                  ? theme.colorScheme.primary.withValues(alpha: 0.06)
                  : null,
            ),
            child: Opacity(
              opacity: textOpacity,
              child: paragraphWidget,
            ),
          ),
        ),
      ],
    );
  }
}