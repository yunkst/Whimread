// ignore_for_file: lines_longer_than_80_chars

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:novel_app/core/theme/reader_palette.dart';
import 'package:novel_app/models/reader_display_settings.dart';
import 'package:novel_app/services/reader_pagination/reader_paginator.dart';
import 'package:novel_app/models/paragraph_metrics.dart';

/// 分页引擎单元测试。
///
/// 用小视口 + 固定样式做确定性断言：页数、整段装页、跨页切分顶格、
/// 锚点换算往返、不丢字不重复、页缓存 LRU 淘汰。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 内容区 300×240，字号 10、行距 2.0 → 行高 20 → 每页 12 行
  const Size box = Size(300, 240);
  const ReaderDisplaySettings settings = ReaderDisplaySettings(
    fontSize: 10,
    lineHeight: 2.0,
    letterSpacingEm: 0,
    indent: false,
  );
  final TextStyle style = ParagraphMetrics.pageBodyStyle(settings: settings);
  const TextScaler scaler = TextScaler.noScaling;

  List<ReaderPageLayout> paginated(List<String> paragraphs) => paginateChapter(
        rawParagraphs: paragraphs,
        settings: settings,
        contentSize: box,
        textScaler: scaler,
      );

  /// 各段在页序列中的字符消耗量（应恰好等于原文长度）
  Map<int, int> consumedPerParagraph(List<ReaderPageLayout> pages) {
    final Map<int, int> consumed = {};
    for (final ReaderPageLayout page in pages) {
      for (final ReaderPageSlice s in page.slices) {
        consumed[s.paragraphIndex] =
            (consumed[s.paragraphIndex] ?? 0) + (s.end - s.start);
      }
    }
    return consumed;
  }

  test('lineHeightPx 与行数度量的口径一致', () {
    expect(ParagraphMetrics.lineHeightPx(style, 10), 20.0);
  });

  test('段内垂直比例与字符偏移可按当前排版往返', () {
    final text = '风' * 1000;
    for (final ratio in const [0.1, 0.25, 0.5, 0.75]) {
      final offset = ReaderPaginator.charOffsetForVerticalRatio(
        text: text,
        verticalRatio: ratio,
        style: style,
        textScaler: scaler,
        width: box.width,
      );
      final restored = ReaderPaginator.verticalRatioForCharOffset(
        text: text,
        charOffset: offset,
        style: style,
        textScaler: scaler,
        width: box.width,
      );
      expect(restored, closeTo(ratio, 0.02));
    }
  });

  test('pageParagraphText：缩进补足与切片豁免', () {
    // 段首无空白 → 补两格
    expect(ParagraphMetrics.pageParagraphText('夜航', indent: true), '　　夜航');
    // 段首已有全角空格 → 不重复补
    expect(ParagraphMetrics.pageParagraphText('　夜航', indent: true), '　夜航');
    // 关闭缩进 → 原样
    expect(ParagraphMetrics.pageParagraphText('夜航', indent: false), '夜航');
    // 跨页续行（start>0）→ 不缩进
    expect(
      ParagraphMetrics.pageParagraphText('夜航', indent: true, start: 3),
      '夜航',
    );
  });

  test('短章：全部整段装进一页', () {
    final pages = paginated(['第一段。', '第二段。', '第三段。']);
    expect(pages.length, 1);
    expect(pages.first.slices.length, 3);
    expect(consumedPerParagraph(pages), {0: 4, 1: 4, 2: 4});
  });

  test('跨页切分：长段被切成多片且顶格续行', () {
    // 300 宽 / 10 号字 ≈ 每行 30 字；视口 12 行/页 ≈ 360 字每页。
    // 一段 1000 字 ≈ 34 行，必跨 ≥3 页。
    final long = '风' * 1000;
    final pages = paginated([long]);

    expect(pages.length, greaterThanOrEqualTo(3));
    // 该段被多片覆盖，拼起来等于原文（不丢字不重复）
    final consumed = consumedPerParagraph(pages);
    expect(consumed[0], 1000);
    // 续行切片顶格（start>0 的切片是段内延续）
    final firstPage = pages.first.slices;
    expect(firstPage.first.start, 0);
    final secondPage = pages[1].slices.first;
    expect(secondPage.paragraphIndex, 0);
    expect(secondPage.start, greaterThan(0));
  });

  test('多段混合：整段装页 + 切分共存，覆盖完整', () {
    final paragraphs = <String>[
      '短段落。',
      '风' * 400, // 约 14 行 → 单独跨页
      '雨' * 400, // 约 14 行 → 单独跨页
      '结尾段。',
    ];
    final pages = paginated(paragraphs);
    final consumed = consumedPerParagraph(pages);
    expect(consumed.length, 4);
    expect(consumed[0], 4);
    expect(consumed[1], 400);
    expect(consumed[2], 400);
    expect(consumed[3], 4);
    // 切片有序（页内 paragraphIndex 单调不减，跨页连续）
    final allSlices = <ReaderPageSlice>[
      for (final p in pages) ...p.slices,
    ];
    for (int i = 1; i < allSlices.length; i++) {
      final prev = allSlices[i - 1];
      final cur = allSlices[i];
      if (prev.paragraphIndex == cur.paragraphIndex) {
        expect(cur.start, prev.end);
      } else {
        expect(cur.paragraphIndex, greaterThan(prev.paragraphIndex));
        expect(cur.start, 0);
      }
    }
  });

  test('锚点换算：positionForPage ↔ pageForPosition 往返', () {
    final pages = paginated(['短句。', '风' * 1000]);
    // 第 0 页锚点
    final p0 = ReaderPaginator.positionForPage(pages, 0);
    expect(p0, (0, 0));
    expect(ReaderPaginator.pageForPosition(pages, 0, 0), 0);

    // 某个跨页段落内的偏移：找第 1 段第一次出现的页
    final hit = pages.indexed
        .where((e) => e.$2.slices.any((s) => s.paragraphIndex == 1))
        .first;
    final pageIdx = hit.$1;
    final anchor = ReaderPaginator.positionForPage(pages, pageIdx);
    expect(anchor, isNotNull);
    expect(
      ReaderPaginator.pageForPosition(pages, anchor!.$1, anchor.$2),
      pageIdx,
    );

    // 末段末尾偏移（ratio≈1 场景）回落到含该段的最后一页
    final lastPageIdx = pages.indexed
        .where((e) => e.$2.slices.any((s) => s.paragraphIndex == 1))
        .last
        .$1;
    expect(ReaderPaginator.pageForPosition(pages, 1, 1000), lastPageIdx);

    // 未知段落 → null
    expect(ReaderPaginator.pageForPosition(pages, 99, 0), isNull);
    expect(ReaderPaginator.positionForPage(pages, 999), isNull);
  });

  test('空章节 → 至少返回一页空页', () {
    final pages = paginated(<String>[]);
    expect(pages, isNotEmpty);
    expect(pages.first.isEmpty, isTrue);
  });

  test('缩进文本参与度量：indent=false 与 true 页数可能不同（冒烟）', () {
    final noIndent = paginateChapter(
      rawParagraphs: ['灯'],
      settings: settings.copyWith(indent: false),
      contentSize: box,
    );
    final indented = paginateChapter(
      rawParagraphs: ['灯'],
      settings: settings.copyWith(indent: true),
      contentSize: box,
    );
    // 单短段两情况下都只占一页，但缩进版的字符区间覆盖含前缀
    expect(noIndent.first.slices.first.end, 1);
    expect(indented.first.slices.first.end, 3);
  });

  test('ReaderPageCache：LRU 容量淘汰与命中刷新', () {
    final cache = ReaderPageCache(capacity: 2);
    final pages = paginated(['一页。']);
    cache.put('a', pages);
    cache.put('b', pages);
    expect(cache.length, 2);
    cache.get('a'); // 触碰 a → b 变最旧
    cache.put('c', pages);
    expect(cache.length, 2);
    expect(cache.get('a'), isNotNull); // a 仍在
    expect(cache.get('b'), isNull); // b 被淘汰
    cache.clear();
    expect(cache.length, 0);
  });

  test('布局键随排版参数变化（缓存失效语义）', () {
    const ReaderDisplaySettings a = ReaderDisplaySettings(fontSize: 18);
    final ReaderDisplaySettings b = a.copyWith(fontSize: 19);
    final ReaderDisplaySettings c =
        a.copyWith(background: ReaderBackground.night);
    expect(a.layoutKey != b.layoutKey, isTrue);
    expect(a.layoutKey == c.layoutKey, isTrue); // 背景不影响排版
  });

  test('极端小页高（键盘/分屏）不死循环：每页至少推进内容', () {
    // 页高 < 2*行高 + padding：此前 availForText < minSplitPx 且当前页为空时
    // pushPage() 后 remaining 不变 → 无限添加空页卡死 UI isolate。
    final pages = paginateChapter(
      rawParagraphs: ['风' * 200],
      settings: settings,
      contentSize: const Size(300, 30),
    );
    // 至少 1 页且切片覆盖全文（不丢字），调用能正常返回
    expect(pages, isNotEmpty);
    final consumed = <int>[];
    for (final p in pages) {
      for (final s in p.slices) {
        consumed.add(s.end - s.start);
      }
    }
    expect(consumed.fold<int>(0, (a, b) => a + b), 200);
  });

  test('textScaler 放大后分页行高同源（页数不减少、不溢出）', () {
    final styled = paginateChapter(
      rawParagraphs: ['风' * 600],
      settings: settings,
      contentSize: box,
      textScaler: const TextScaler.linear(2.0),
    );
    final normal = paginateChapter(
      rawParagraphs: ['风' * 600],
      settings: settings,
      contentSize: box,
    );
    expect(styled.length, greaterThan(normal.length));
    expect(
      styled
          .expand((p) => p.slices)
          .fold<int>(0, (a, s) => a + s.end - s.start),
      600,
    );
  });

  test('真实样本：五段短章 240 高小视口下成多页且每页行数不超界', () {
    final paragraphs = List<String>.generate(
        5, (i) => '第${i + 1}段。${'墨色在纸上洇开，灯笼的光落在江面上。' * 8}');
    final pages = paginated(paragraphs);
    expect(pages.length, greaterThan(1));
    // 像素预算口径：每页 Σ（文本高 + 段落上下 padding）≤ 页高
    const double slicePadV = ParagraphMetrics.containerPaddingV * 2;
    for (int p = 0; p < pages.length; p++) {
      double used = 0;
      for (final s in pages[p].slices) {
        final text = paragraphs[s.paragraphIndex].substring(s.start, s.end);
        final tp = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: box.width);
        used += tp.height + slicePadV;
        tp.dispose();
      }
      expect(used, lessThanOrEqualTo(box.height + 0.5),
          reason: '第 $p 页累计高度 $used 超出页高 ${box.height}');
    }
  });
}
