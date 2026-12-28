import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/theme/reader_palette.dart';
import 'package:novel_app/models/reader_display_settings.dart';
import 'package:novel_app/models/reader_mark.dart';
import 'package:novel_app/widgets/paragraph_widget.dart';
import 'package:novel_app/widgets/reader/chapter_block_measurer.dart';
import 'package:novel_app/models/paragraph_metrics.dart';
import 'package:novel_app/widgets/reader/reader_chapter_segment.dart';
import 'package:novel_app/widgets/reader/reader_content_view.dart';

const _chapterUrl = 'chapter-1';

ReaderChapterSegment _segment(String paragraph) => ReaderChapterSegment(
      chapterUrl: _chapterUrl,
      chapterTitle: '第一章',
      paragraphs: [paragraph],
    );

Widget _host({
  required ReaderChapterSegment segment,
  required ReaderDisplaySettings settings,
  ReaderBackground palette = ReaderBackground.paper,
  required ScrollController scrollController,
  bool isEditMode = false,
  double textBrightness = 1.0,
  ({int start, int end})? Function(String, int)? selectionProvider,
  Map<String, List<ReaderMark>> marksByChapter = const {},
  void Function(String, int, String, int, Offset)? onSentenceLongPress,
  VoidCallback? onMarkTap,
}) {
  return MaterialApp(
    home: Scaffold(
      body: ReaderContentView(
        segments: [segment],
        blockStartKeys: const {},
        settings: settings,
        palette: palette,
        textBrightness: textBrightness,
        isEditMode: isEditMode,
        isAutoScrolling: false,
        selectionProvider: selectionProvider,
        marksByChapter: marksByChapter,
        onSentenceLongPress: onSentenceLongPress,
        onMarkTap: onMarkTap == null ? null : (_, __, ___) => onMarkTap(),
        onContentChanged: (_, __) {},
        scrollController: scrollController,
        onPointerDown: () {},
        onPointerUp: () {},
      ),
    ),
  );
}

Iterable<TextSpan> _descendantSpans(InlineSpan span) sync* {
  if (span is TextSpan) {
    yield span;
    for (final child in span.children ?? const <InlineSpan>[]) {
      yield* _descendantSpans(child);
    }
  }
}

void main() {
  group('ParagraphMetrics', () {
    test('完整排版字段进入唯一正文样式，分页别名保持同源', () {
      const settings = ReaderDisplaySettings(
        fontSize: 21,
        lineHeight: 2.2,
        letterSpacingEm: 0.06,
        fontFamily: ReaderFontFamily.sans,
        bold: true,
      );

      final style = ParagraphMetrics.bodyStyle(settings: settings);
      expect(style.fontSize, 21);
      expect(style.height, 2.2);
      expect(style.letterSpacing, closeTo(21 * 0.06, 0.0001));
      expect(style.fontFamily, ReaderFontFamily.sans.family);
      expect(style.fontFamilyFallback, ReaderFontFamily.sans.fallback);
      expect(style.fontWeight, FontWeight.w600);
      expect(ParagraphMetrics.pageBodyStyle(settings: settings), style);
    });

    test('系统字体不写入 fontFamily，内容宽使用页边距', () {
      const settings = ReaderDisplaySettings(
        fontFamily: ReaderFontFamily.system,
        pageMargin: 34,
      );
      final style = ParagraphMetrics.bodyStyle(settings: settings);
      expect(style.fontFamily, isNull);
      expect(style.fontFamilyFallback, isNull);
      expect(ParagraphMetrics.listContentWidth(800, pageMargin: 34), 732);
      expect(settings.pageMargin, 34);
    });

    test('段首缩进去重且跨页切片不补缩进', () {
      expect(ParagraphMetrics.pageParagraphText('正文', indent: true), '　　正文');
      expect(ParagraphMetrics.pageParagraphText('　正文', indent: true), '　正文');
      expect(ParagraphMetrics.pageParagraphText(' 正文', indent: true), ' 正文');
      expect(ParagraphMetrics.pageParagraphText('正文', indent: false), '正文');
      expect(
        ParagraphMetrics.pageParagraphText('正文', indent: true, start: 2),
        '正文',
      );
    });
  });

  testWidgets('滚动阅读应用完整排版、背景墨色、选区与划线色', (tester) async {
    final scrollController = ScrollController();
    addTearDown(scrollController.dispose);
    const settings = ReaderDisplaySettings(
      fontSize: 21,
      lineHeight: 2.2,
      letterSpacingEm: 0.06,
      pageMargin: 34,
      fontFamily: ReaderFontFamily.sans,
      align: ReaderTextAlign.left,
      bold: true,
      indent: true,
    );
    const paragraph = '一二三四五六七八九十';
    final mark = ReaderMark(
      novelUrl: 'novel-1',
      chapterUrl: _chapterUrl,
      paragraphIndex: 0,
      selStart: 0,
      selEnd: 2,
      selectedText: '一二',
      kind: ReaderMarkKind.highlight,
      createdAt: 0,
      updatedAt: 0,
    );

    await tester.pumpWidget(_host(
      segment: _segment(paragraph),
      settings: settings,
      palette: ReaderBackground.night,
      scrollController: scrollController,
      selectionProvider: (_, __) => (start: 0, end: 2),
      marksByChapter: {
        _chapterUrl: [mark]
      },
      onMarkTap: () {},
    ));
    await tester.pumpAndSettle();

    final list = tester.widget<ListView>(find.byType(ListView));
    expect(
        list.padding, const EdgeInsets.symmetric(horizontal: 34, vertical: 16));
    final widget = tester.widget<ParagraphWidget>(find.byType(ParagraphWidget));
    expect(widget.paragraph, '　　$paragraph');
    expect(widget.trimText, isFalse);
    expect(widget.fontSize, settings.fontSize);
    expect(widget.styleOverride!.fontSize, settings.fontSize);
    expect(widget.styleOverride!.height, settings.lineHeight);
    expect(widget.styleOverride!.letterSpacing, settings.letterSpacingEm * 21);
    expect(widget.styleOverride!.fontFamily, ReaderFontFamily.sans.family);
    expect(widget.styleOverride!.fontWeight, FontWeight.w600);
    expect(widget.textAlign, TextAlign.left);
    expect(widget.textColorOverride, ReaderBackground.night.inkColor);
    expect(widget.selectionColor, ReaderBackground.night.selectionColor);
    expect(widget.markHighlightColor, ReaderBackground.night.highlightColor);

    final spans = _descendantSpans(
      (tester
          .widget<RichText>(find
              .descendant(
                of: find.byType(ParagraphWidget),
                matching: find.byType(RichText),
              )
              .first)
          .text),
    );
    expect(
        spans.any((s) =>
            s.style?.backgroundColor == ReaderBackground.night.selectionColor),
        isTrue);
  });

  testWidgets('无选区时划线使用 palette 高亮色', (tester) async {
    final scrollController = ScrollController();
    addTearDown(scrollController.dispose);
    const paragraph = '一二三四五六';
    final mark = ReaderMark(
      novelUrl: 'novel-1',
      chapterUrl: _chapterUrl,
      paragraphIndex: 0,
      selStart: 1,
      selEnd: 3,
      selectedText: '二三',
      kind: ReaderMarkKind.highlight,
      createdAt: 0,
      updatedAt: 0,
    );

    await tester.pumpWidget(_host(
      segment: _segment(paragraph),
      settings: const ReaderDisplaySettings(),
      palette: ReaderBackground.sepia,
      scrollController: scrollController,
      marksByChapter: {
        _chapterUrl: [mark]
      },
      onMarkTap: () {},
    ));
    await tester.pumpAndSettle();

    final spans = _descendantSpans(
      (tester
          .widget<RichText>(find
              .descendant(
                of: find.byType(ParagraphWidget),
                matching: find.byType(RichText),
              )
              .first)
          .text),
    );
    expect(
        spans.any((s) =>
            s.style?.backgroundColor == ReaderBackground.sepia.highlightColor),
        isTrue);
  });

  testWidgets('缩进展示文本的长按偏移仍为 trim 坐标', (tester) async {
    final scrollController = ScrollController();
    addTearDown(scrollController.dispose);
    const paragraph = '一二三四五六七八九十甲乙丙丁戊己庚辛壬癸';
    int? capturedOffset;
    String? capturedParagraph;

    await tester.pumpWidget(_host(
      segment: _segment(paragraph),
      settings: const ReaderDisplaySettings(
        fontSize: 20,
        letterSpacingEm: 0,
        fontFamily: ReaderFontFamily.system,
        align: ReaderTextAlign.left,
      ),
      scrollController: scrollController,
      onSentenceLongPress: (_, __, text, offset, ___) {
        capturedParagraph = text;
        capturedOffset = offset;
      },
    ));
    await tester.pumpAndSettle();

    final topLeft = tester.getTopLeft(find.byType(ParagraphWidget));
    // 两个全角缩进 + 正文约 2.5 字 → trim 坐标约 2。
    final gesture = await tester.startGesture(
      topLeft + const Offset(8 + 4.5 * 20, 10),
    );
    await tester.pump(const Duration(milliseconds: 650));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(capturedParagraph, paragraph);
    expect(capturedOffset, isNotNull);
    expect(capturedOffset, inInclusiveRange(1, 4));
  });

  testWidgets('全文编辑态应用统一字体、行距、字距、对齐与页边距', (tester) async {
    final scrollController = ScrollController();
    addTearDown(scrollController.dispose);
    const settings = ReaderDisplaySettings(
      fontSize: 23,
      lineHeight: 1.6,
      letterSpacingEm: 0.06,
      pageMargin: 24,
      fontFamily: ReaderFontFamily.sans,
      align: ReaderTextAlign.left,
      bold: true,
    );

    await tester.pumpWidget(_host(
      segment: _segment('编辑内容'),
      settings: settings,
      palette: ReaderBackground.night,
      scrollController: scrollController,
      isEditMode: true,
    ));
    await tester.pumpAndSettle();

    final list = tester.widget<ListView>(find.byType(ListView));
    expect(
        list.padding, const EdgeInsets.symmetric(horizontal: 24, vertical: 16));
    final editor = tester.widget<TextField>(find.byType(TextField));
    expect(editor.style!.fontSize, 23);
    expect(editor.style!.height, 1.6);
    expect(editor.style!.letterSpacing, closeTo(23 * 0.06, 0.0001));
    expect(editor.style!.fontFamily, ReaderFontFamily.sans.family);
    expect(editor.style!.fontWeight, FontWeight.w600);
    expect(editor.style!.color, ReaderBackground.night.inkColor);
    expect(editor.textAlign, TextAlign.left);
  });

  testWidgets('章节测高与滚动渲染高度一致', (tester) async {
    final scrollController = ScrollController();
    addTearDown(scrollController.dispose);
    const settings = ReaderDisplaySettings(
      fontSize: 19,
      lineHeight: 2.2,
      letterSpacingEm: 0.06,
      pageMargin: 34,
      fontFamily: ReaderFontFamily.serif,
      align: ReaderTextAlign.justify,
      bold: true,
      indent: true,
    );
    const paragraph = '这是一段用于验证滚动渲染与 TextPainter 测高完全一致的长正文，'
        '它会跨越多个视觉行，从而把字号、行距、字距、字体、缩进与内容宽全部纳入度量。';

    await tester.pumpWidget(_host(
      segment: _segment(paragraph),
      settings: settings,
      scrollController: scrollController,
    ));
    await tester.pumpAndSettle();

    final dividerFinder = find.byType(ReaderChapterDivider);
    final paragraphFinder = find.byType(ParagraphWidget);
    final actual = tester.getSize(dividerFinder).height +
        tester.getSize(paragraphFinder).height;
    final list = tester.widget<ListView>(find.byType(ListView));
    final contentWidth = tester.getSize(find.byType(ListView)).width -
        (list.padding ?? EdgeInsets.zero).resolve(TextDirection.ltr).horizontal;
    final measured = ChapterBlockMeasurer.blockHeight(
      context: tester.element(dividerFinder),
      dividerTitle: '第一章',
      paragraphs: const [paragraph],
      settings: settings,
      contentWidth: contentWidth,
    );

    expect(measured, closeTo(actual, 0.01));
  });
}
