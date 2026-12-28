import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/theme/reader_palette.dart';
import '../../models/reader_display_settings.dart';
import '../../models/reader_mark.dart';
import '../paragraph_widget.dart';
import '../../models/paragraph_metrics.dart';
import 'reader_chapter_segment.dart';

/// ReaderContentView - 阅读器内容视图
///
/// 职责：
/// - 按序显示已拼接章节分段（无限滚动：上/下章内容由上层追加进 [segments]）
/// - 支持触摸事件处理自动滚动
/// - 处理滚动通知
/// - 支持全文连续编辑模式（仅展示当前章）
///
/// 依赖：
/// - ParagraphWidget (段落组件)
/// - ReaderChapterSegment / ReaderFlatLayout (分段与扁平布局换算)
class ReaderContentView extends StatefulWidget {
  /// 已拼接章节分段（按显示顺序；编辑模式仅应传入当前章一段）
  final List<ReaderChapterSegment> segments;

  /// 章节起点标记的 GlobalKey（key = 章节 URL），由阅读页持有，
  /// 用于当前章检测与定位；视图按段把标记渲染为 0 高度条目
  final Map<String, GlobalKey> blockStartKeys;

  /// 完整阅读排版设置。滚动与编辑态必须与分页使用同一套字段。
  final ReaderDisplaySettings settings;

  /// 阅读背景色板（正文、选区、划线均从此取值）。
  final ReaderBackground palette;

  /// 兼容旧调用；阅读渲染实际使用 [settings.fontSize]。
  final double? fontSize;

  final double textBrightness;
  final bool isEditMode;
  final bool isAutoScrolling;

  /// 长按选句回调：[charOffset] 为 trim 后段落文本内的字符偏移
  final void Function(String chapterUrl, int paragraphIndex, String paragraph,
      int charOffset, Offset globalPosition)? onSentenceLongPress;

  /// 当前选区（trim 坐标）查询：返回该段落是否处于选中态及范围
  final ({int start, int end})? Function(String chapterUrl, int paragraphIndex)?
      selectionProvider;

  /// 选区高亮背景色（阅读背景 r-sel 色 / 滚动模式固定琥珀）
  final Color? selectionColor;

  /// 各章节划词标注（key = 章节 URL；正文划线高亮 + 尾随标记数据源）
  final Map<String, List<ReaderMark>> marksByChapter;

  /// 划线高亮背景色（阅读背景 r-hl 色；null = 不渲染标记）
  final Color? markHighlightColor;

  /// 点击尾随标记图标（打开回看气泡）
  final void Function(
      String chapterUrl, ReaderMark mark, Offset globalPosition)? onMarkTap;

  /// 揭示动画播完回调（父层据此撤销该段的旧文本占位与登记）
  final void Function(String chapterUrl, int index, String revealedText)?
      onParagraphRevealComplete;

  /// 内容变化回调
  /// - [index] 段落索引（-1 表示全文编辑，>=0 表示段落编辑）
  /// - [newContent] 新的内容
  final Function(int index, String newContent) onContentChanged;
  final ScrollController scrollController;
  final Function() onPointerDown;
  final Function() onPointerUp;

  /// 可选的外置全文编辑控制器。阅读页保存时直接读取最新文本，避免
  /// debounce 尚未触发导致最后一段输入丢失。
  final TextEditingController? fullTextController;

  const ReaderContentView({
    super.key,
    required this.segments,
    required this.blockStartKeys,
    required this.settings,
    required this.palette,
    this.fontSize,
    this.textBrightness = 1.0,
    required this.isEditMode,
    required this.isAutoScrolling,
    this.onSentenceLongPress,
    this.selectionProvider,
    this.selectionColor,
    this.marksByChapter = const {},
    this.markHighlightColor,
    this.onMarkTap,
    this.onParagraphRevealComplete,
    required this.onContentChanged,
    required this.scrollController,
    required this.onPointerDown,
    required this.onPointerUp,
    this.fullTextController,
  });

  @override
  State<ReaderContentView> createState() => _ReaderContentViewState();
}

class _ReaderContentViewState extends State<ReaderContentView> {
  late TextEditingController _fullTextController;
  late final bool _ownsFullTextController;
  Timer? _debounceTimer;
  bool _editDirty = false;

  /// 编辑模式全文（当前章段落按空行连接）
  List<String> _editParagraphs(ReaderContentView widget) =>
      widget.segments.expand((s) => s.paragraphs).toList();

  @override
  void initState() {
    super.initState();
    _ownsFullTextController = widget.fullTextController == null;
    _fullTextController = widget.fullTextController ??
        TextEditingController(
          text: _editParagraphs(widget).join('\n\n'),
        );
    // 分页 → 编辑时 ReaderContentView 首次挂载，外置控制器仍是空值。
    // 必须在 initState 同步当前章正文，不能依赖 didUpdateWidget 的边沿触发。
    if (widget.isEditMode) {
      _fullTextController.text = _editParagraphs(widget).join('\n\n');
    }
  }

  bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void didUpdateWidget(ReaderContentView oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.isEditMode && !widget.isEditMode) {
      widget.onContentChanged(-1, _fullTextController.text);
      _editDirty = false;
    }

    final oldParagraphs = _editParagraphs(oldWidget);
    final newParagraphs = _editParagraphs(widget);
    final paragraphsChanged = oldParagraphs.length != newParagraphs.length ||
        !_listEquals(oldParagraphs, newParagraphs);
    if (!oldWidget.isEditMode && widget.isEditMode) {
      // 从多章拼接阅读态进入编辑态时，编辑器只能包含当前章。
      _fullTextController.text = newParagraphs.join('\n\n');
      _editDirty = false;
    } else if (widget.isEditMode && paragraphsChanged && !_editDirty) {
      // 编辑 surface 首次挂载时若章节块尚未同步，后续正文到达仍要补齐；
      // 但用户已经输入后不得用旧正文覆盖编辑内容。
      _fullTextController.text = newParagraphs.join('\n\n');
    } else if (!widget.isEditMode && paragraphsChanged) {
      _fullTextController.text = newParagraphs.join('\n\n');
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    if (_ownsFullTextController) _fullTextController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isEditMode) {
      return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => widget.onPointerDown(),
        onPointerUp: (_) => widget.onPointerUp(),
        // 编辑态继续复用 ListView：若换成 SingleChildScrollView，切换帧会
        // 先 attach 新 ScrollPosition、再 detach 旧 Position；同帧监听同一
        // controller 的 ReaderScrollProgress 读取 controller.position 就会
        // 触发「attached to multiple scroll views」断言。
        child: ListView(
          controller: widget.scrollController,
          padding: EdgeInsets.symmetric(
            horizontal: widget.settings.pageMargin,
            vertical: 16.0,
          ),
          children: [_buildFullTextEditor()],
        ),
      );
    }

    return _buildReadingMode(context);
  }

  Widget _buildFullTextEditor() {
    final style = ParagraphMetrics.bodyStyle(settings: widget.settings);
    return TextField(
      controller: _fullTextController,
      maxLines: null,
      textAlign: widget.settings.align.textAlign,
      decoration: InputDecoration(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.3),
          ),
        ),
        filled: true,
        fillColor:
            Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.05),
        hintText: '开始编辑章节内容...',
        hintStyle: TextStyle(
          color: widget.palette.inkDimColor,
        ),
        contentPadding: const EdgeInsets.all(16.0),
      ),
      style: style.copyWith(color: _textColor),
      onChanged: (value) {
        _editDirty = true;
        _debounceTimer?.cancel();
        _debounceTimer = Timer(const Duration(milliseconds: 300), () {
          widget.onContentChanged(-1, value);
        });
      },
    );
  }

  Color get _textColor {
    final ink = widget.palette.inkColor;
    final brightness = widget.textBrightness.clamp(0.0, 1.0);
    return ink.withValues(alpha: ink.a * brightness);
  }

  Widget _buildReadingMode(BuildContext context) {
    final layout = ReaderFlatLayout(widget.segments);
    final style = ParagraphMetrics.bodyStyle(settings: widget.settings);
    final textAlign = widget.settings.align.textAlign;
    final selectionColor =
        widget.selectionColor ?? widget.palette.selectionColor;
    final markHighlightColor =
        widget.markHighlightColor ?? widget.palette.highlightColor;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => widget.onPointerDown(),
      onPointerUp: (_) => widget.onPointerUp(),
      child: ListView.builder(
        controller: widget.scrollController,
        padding: EdgeInsets.symmetric(
          horizontal: widget.settings.pageMargin,
          vertical: 16.0,
        ),
        itemCount: layout.itemCount,
        itemBuilder: (context, index) {
          // 尾部占位（末章底部留白）
          if (index == layout.itemCount - 1) {
            return const SizedBox(height: 160);
          }

          // 章节分隔线（每章起点，携带章节级 GlobalKey 供上层采样/检测/定位）
          final markerUrl = layout.markerChapterUrlAt(index);
          if (markerUrl != null) {
            final markerKey = widget.blockStartKeys[markerUrl];
            final markerSegment = widget.segments.firstWhere(
              (s) => s.chapterUrl == markerUrl,
            );
            return ReaderChapterDivider(
              key: markerKey,
              title: markerSegment.chapterTitle,
            );
          }

          final paragraphInfo = layout.paragraphAt(index);
          if (paragraphInfo == null) {
            return const SizedBox.shrink();
          }
          final (chapterUrl, paragraphIndex, paragraph) = paragraphInfo;
          final segment = widget.segments.firstWhere(
            (s) => s.chapterUrl == chapterUrl,
          );
          final reveal = segment.pendingReveals[paragraphIndex];
          final displayText = ParagraphMetrics.pageParagraphText(
            paragraph.trim(),
            indent: widget.settings.indent,
          );

          return ParagraphWidget(
            // 稳定 key：顶部拼接插入条目时元素可跨索引匹配，
            // 避免段落 State（揭示动画等）错挂到别的段落
            key: ValueKey('p_${chapterUrl}_$paragraphIndex'),
            paragraph: displayText,
            index: paragraphIndex,
            fontSize: widget.settings.fontSize,
            textBrightness: widget.textBrightness,
            isEditMode: false,
            trimText: false,
            styleOverride: style,
            textAlign: textAlign,
            textColorOverride: _textColor,
            revealNewText: reveal,
            onRevealComplete: widget.onParagraphRevealComplete == null
                ? null
                : (i, text) =>
                    widget.onParagraphRevealComplete!(chapterUrl, i, text),
            onLongPressAt: widget.onSentenceLongPress == null
                ? null
                : (offset, pos) => widget.onSentenceLongPress!(
                    chapterUrl, paragraphIndex, paragraph.trim(), offset, pos),
            selection:
                widget.selectionProvider?.call(chapterUrl, paragraphIndex),
            selectionColor: selectionColor,
            marks: widget.marksByChapter[chapterUrl]
                    ?.where((m) => m.paragraphIndex == paragraphIndex)
                    .toList() ??
                const <ReaderMark>[],
            markHighlightColor: markHighlightColor,
            onMarkTap: widget.onMarkTap == null
                ? null
                : (mark, pos) => widget.onMarkTap!(chapterUrl, mark, pos),
          );
        },
      ),
    );
  }
}
