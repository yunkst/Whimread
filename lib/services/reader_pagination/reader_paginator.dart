/// 阅读器分页引擎（UI 2.0，design/ui-redesign-v4.html · 05 阅读器）
///
/// TextPainter 按行度量切页：整段贪心装页，装不下的段落按剩余行数
/// 二分字符偏移切分（跨页续行顶格）。行数度量与实际渲染共用
/// [ParagraphMetrics.pageBodyStyle] 与同源 textScaler，保证所见即所测。
///
/// 性能：纯 TextPainter 计算（不挂 widget），一章数千字符毫秒级；
/// 页缓存按「章节 URL + 排版参数」LRU，设置变化即整章重排。
library;

import 'package:flutter/material.dart';

import '../../models/reader_display_settings.dart';
import '../../models/paragraph_metrics.dart';

/// 页内一个段落切片（坐标为该段展示文本的字符区间，含头不含尾）
class ReaderPageSlice {
  /// 段落在章节内的序号（与 ParagraphWidget 的 index、标注表键一致）
  final int paragraphIndex;

  /// 展示文本区间 [start, end)
  final int start;
  final int end;

  const ReaderPageSlice({
    required this.paragraphIndex,
    required this.start,
    required this.end,
  });

  @override
  bool operator ==(Object other) =>
      other is ReaderPageSlice &&
      other.paragraphIndex == paragraphIndex &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(paragraphIndex, start, end);

  @override
  String toString() => 'Slice(p$paragraphIndex:$start-$end)';
}

/// 一页的排版结果
class ReaderPageLayout {
  final List<ReaderPageSlice> slices;

  const ReaderPageLayout(this.slices);

  bool get isEmpty => slices.isEmpty;

  @override
  String toString() => 'Page(${slices.length}slices)';
}

/// 分页输入
class ReaderPaginationInput {
  /// 各段展示文本（已按缩进设置经 [ParagraphMetrics.pageParagraphText] 处理；
  /// 空串段落由调用方过滤）
  final List<String> paragraphs;

  /// 正文样式（ParagraphMetrics.pageBodyStyle 构建；height 倍数参与行高）
  final TextStyle style;

  /// 系统字体缩放（与渲染同源）
  final TextScaler textScaler;

  /// 正文可用区域（页高 − 上下留白、页宽 − 左右边距；见 ReaderPageView）
  final Size contentSize;

  /// 一页至少容纳多少行才允许把段落切分到这里（防孤行；不足则整段去下页）
  final int minSplitLines;

  const ReaderPaginationInput({
    required this.paragraphs,
    required this.style,
    this.textScaler = TextScaler.noScaling,
    required this.contentSize,
    this.minSplitLines = 2,
  });
}

/// 章节分页器：纯函数式排版，结果可整体缓存。
abstract final class ReaderPaginator {
  /// 把一章切页。
  ///
  /// 像素预算制：每个切片占「文本高 + 段落容器上下 padding」，页内累计
  /// 不超过 contentSize.height——与渲染侧 ParagraphWidget（同 style、
  /// 同 textScaler、同宽度、同 padding）逐像素一致。
  /// 保证：每页 slices 拼接起来恰好覆盖全部非空段落（不丢字不重复）；
  /// 单段超长会连续占据多页。
  static List<ReaderPageLayout> layout(ReaderPaginationInput input) {
    final double width = input.contentSize.width;
    final double height = input.contentSize.height;
    assert(width > 0 && height > 0, 'contentSize 必须为正');
    final double lineHeightPx = _scaledLineHeight(input);
    final double slicePadV = ParagraphMetrics.containerPaddingV * 2;
    // 切分所需的最小文本像素（由最小行数换算）
    final double minSplitPx = input.minSplitLines * lineHeightPx;

    final List<ReaderPageLayout> pages = <ReaderPageLayout>[];
    List<ReaderPageSlice> current = <ReaderPageSlice>[];
    double used = 0;

    void pushPage() {
      pages.add(ReaderPageLayout(current));
      current = <ReaderPageSlice>[];
      used = 0;
    }

    for (int i = 0; i < input.paragraphs.length; i++) {
      String remaining = input.paragraphs[i];
      if (remaining.isEmpty) continue;
      int offset = 0;
      while (remaining.isNotEmpty) {
        final double sliceHeight = _textHeight(remaining, input) + slicePadV;
        if (used + sliceHeight <= height) {
          current.add(ReaderPageSlice(
              paragraphIndex: i,
              start: offset,
              end: offset + remaining.length));
          used += sliceHeight;
          break;
        }
        final double availForText = height - used - slicePadV;
        final int lines =
            availForText > 0 ? (availForText / lineHeightPx).floor() : 0;
        final bool canSplit = availForText >= minSplitPx && lines >= 1;
        if (!canSplit && current.isNotEmpty) {
          // 剩余空间不足最小行数：整段去下页（当前页已推进，不会死循环）
          pushPage();
          continue;
        }
        // 当前页为空：即使页高/剩余空间不足以满足 minSplitLines，也必须
        // 至少放入一行/一个字符，否则 pushPage() 后 remaining 不变会无限
        // 生成空页（小视口+大 textScaler 下会卡死 UI isolate）。
        final int budgetLines = lines >= 1 ? lines : 1;
        final int cut = _offsetForLines(remaining, budgetLines, input);
        final int safeCut = _safeCut(remaining, cut > 0 ? cut : 1);
        current.add(ReaderPageSlice(
            paragraphIndex: i, start: offset, end: offset + safeCut));
        pushPage();
        remaining = remaining.substring(safeCut);
        offset += safeCut;
      }
    }
    if (current.isNotEmpty) pages.add(ReaderPageLayout(current));
    if (pages.isEmpty) pages.add(const ReaderPageLayout([]));
    return pages;
  }

  /// 一次排版的 TextPainter（方法内复用，layout 结束即释放）
  static final TextPainter _painter = TextPainter(
    textDirection: TextDirection.ltr,
  );

  /// 文本净高（不含段落容器 padding；与渲染 Text 同宽同样式）
  static double _textHeight(String text, ReaderPaginationInput input) {
    _painter.text = TextSpan(text: text, style: input.style);
    _painter.textScaler = input.textScaler;
    _painter.maxLines = null;
    _painter.layout(maxWidth: input.contentSize.width);
    return _painter.height;
  }

  /// 实际行高（含系统 textScaler，与渲染/测高同源）。
  static double _scaledLineHeight(ReaderPaginationInput input) {
    final double baseFont = input.style.fontSize ?? 16.0;
    final double scaledFont = input.textScaler.scale(baseFont);
    return scaledFont * (input.style.height ?? 1.0);
  }

  /// 切点边界修正：不拆代理对（emoji/扩展汉字），尽量不拆 ASCII 单词。
  static int _safeCut(String text, int cut) {
    if (text.isEmpty) return 0;
    int c = cut.clamp(1, text.length);
    if (c < text.length) {
      final int prev = text.codeUnitAt(c - 1);
      if (prev >= 0xD800 && prev <= 0xDBFF) {
        // 落在代理对中间 → 并入完整字符
        c = (c + 1).clamp(1, text.length);
      }
    }
    bool isWordUnit(int u) =>
        (u >= 0x30 && u <= 0x39) ||
        (u >= 0x41 && u <= 0x5A) ||
        (u >= 0x61 && u <= 0x7A) ||
        u == 0x27;
    if (c > 0 && c < text.length) {
      if (isWordUnit(text.codeUnitAt(c - 1)) &&
          isWordUnit(text.codeUnitAt(c))) {
        int b = c;
        while (b > 0 && isWordUnit(text.codeUnitAt(b - 1))) {
          b--;
        }
        if (b > 0) c = b;
      }
    }
    return c;
  }

  /// 最多容纳 n 行时的字符切点（二分：前缀行数 ≤ n 的最大偏移）
  static int _offsetForLines(String text, int n, ReaderPaginationInput input) {
    final double lineHeightPx = _scaledLineHeight(input);
    final double budget = n * lineHeightPx;
    int lo = 0, hi = text.length;
    while (lo < hi) {
      final int mid = (lo + hi + 1) >> 1;
      if (_textHeight(text.substring(0, mid), input) <= budget) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  // ─── 锚点换算（与滚动模式 ReadingAnchor 互通）────────────────────

  /// 将段内垂直比例换算为字符偏移（当前 ReadingAnchor 语义）。
  /// 旧分页锚点按字符比例存储，由调用方在 [semanticVersion] 为空时走旧路径。
  static int charOffsetForVerticalRatio({
    required String text,
    required double verticalRatio,
    required TextStyle style,
    required TextScaler textScaler,
    required double width,
  }) {
    if (text.isEmpty || verticalRatio <= 0) return 0;
    if (verticalRatio >= 1) return text.length;
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout(maxWidth: width);
    try {
      final position = painter.getPositionForOffset(
        Offset(0, painter.height * verticalRatio),
      );
      return position.offset.clamp(0, text.length);
    } finally {
      painter.dispose();
    }
  }

  /// 将页首字符偏移换算为段内垂直比例（当前 ReadingAnchor 语义）。
  static double verticalRatioForCharOffset({
    required String text,
    required int charOffset,
    required TextStyle style,
    required TextScaler textScaler,
    required double width,
  }) {
    if (text.isEmpty) return 0;
    final offset = charOffset.clamp(0, text.length);
    if (offset == 0) return 0;
    if (offset == text.length) return 1;
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout(maxWidth: width);
    try {
      final caret = painter.getOffsetForCaret(
        TextPosition(offset: offset),
        Rect.zero,
      );
      if (painter.height <= 0) return 0;
      return (caret.dy / painter.height).clamp(0.0, 1.0);
    } finally {
      painter.dispose();
    }
  }

  /// 在 pages 里找包含 (paragraphIndex, charOffset) 的页；找不到返回 null
  static int? pageForPosition(
      List<ReaderPageLayout> pages, int paragraphIndex, int charOffset) {
    for (int p = 0; p < pages.length; p++) {
      for (final ReaderPageSlice s in pages[p].slices) {
        if (s.paragraphIndex != paragraphIndex) continue;
        if (charOffset >= s.start && charOffset < s.end) return p;
      }
    }
    // 恰好落在末段末尾（如 ratio≈1）：回退到含该段最后一片的页
    for (int p = pages.length - 1; p >= 0; p--) {
      for (final ReaderPageSlice s in pages[p].slices) {
        if (s.paragraphIndex == paragraphIndex) return p;
      }
    }
    return null;
  }

  /// 页首锚点位置（取该页第一个切片的段序号 + 起始偏移）
  static (int paragraphIndex, int charOffset)? positionForPage(
      List<ReaderPageLayout> pages, int pageIndex) {
    if (pageIndex < 0 || pageIndex >= pages.length) return null;
    final List<ReaderPageSlice> slices = pages[pageIndex].slices;
    if (slices.isEmpty) return null;
    return (slices.first.paragraphIndex, slices.first.start);
  }
}

/// 分页结果缓存：key = 章节URL + 排版参数键（ReaderDisplaySettings.layoutKey
/// + contentSize），LRU 淘汰，防止长篇连续翻章内存膨胀。
class ReaderPageCache {
  final int capacity;
  final Map<String, List<ReaderPageLayout>> _map = {};

  ReaderPageCache({this.capacity = 3});

  List<ReaderPageLayout>? get(String key) {
    final List<ReaderPageLayout>? pages = _map.remove(key);
    if (pages == null) return null;
    _map[key] = pages; // 触碰移到最新
    return pages;
  }

  void put(String key, List<ReaderPageLayout> pages) {
    _map.remove(key);
    _map[key] = pages;
    while (_map.length > capacity) {
      _map.remove(_map.keys.first);
    }
  }

  /// 排版参数变化（字号/行距/字体/边距…或窗口尺寸）后整体失效
  void clear() => _map.clear();

  int get length => _map.length;
}

/// 组合 helper：按展示文本对一章完整切页（样式/缩进取自显示设置）
List<ReaderPageLayout> paginateChapter({
  required List<String> rawParagraphs,
  required ReaderDisplaySettings settings,
  required Size contentSize,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  final TextStyle style = ParagraphMetrics.pageBodyStyle(settings: settings);
  final List<String> display = <String>[
    for (final String raw in rawParagraphs)
      if (raw.trim().isNotEmpty)
        ParagraphMetrics.pageParagraphText(raw.trim(), indent: settings.indent),
  ];
  return ReaderPaginator.layout(ReaderPaginationInput(
    paragraphs: display,
    style: style,
    textScaler: textScaler,
    contentSize: contentSize,
  ));
}
