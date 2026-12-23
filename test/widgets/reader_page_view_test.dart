// ignore_for_file: lines_longer_than_80_chars

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:novel_app/core/theme/reader_palette.dart';
import 'package:novel_app/models/reader_display_settings.dart';
import 'package:novel_app/models/reading_anchor.dart';
import 'package:novel_app/widgets/reader/reader_page_view.dart';

/// 分页表面 widget 测试：三区点击翻页、中间呼出菜单回调、
/// 末页/首页边界回调、锚点恢复定位、controller 页数查询。
///
/// 文本用重复汉字（CJK 无空格断词，度量稳定）；视口用小尺寸放大翻页次数。
Widget _host({
  required List<String> paragraphs,
  ReaderDisplaySettings settings = const ReaderDisplaySettings(
    fontSize: 10,
    lineHeight: 2.0,
    letterSpacingEm: 0,
    indent: false,
  ),
  ValueChanged<int>? onPageSettled,
  VoidCallback? onCenterTap,
  VoidCallback? onRequestNextChapter,
  VoidCallback? onRequestPreviousChapter,
  ReadingAnchor? initialAnchor,
  ReaderPageViewController? controller,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 300,
          height: 240,
          child: ReaderPageView(
            rawParagraphs: paragraphs,
            settings: settings,
            palette: ReaderBackground.paper,
            pageInsets: EdgeInsets.zero,
            chapterKey: 'ch-1',
            initialAnchor: initialAnchor,
            onPagesReady: (_) {},
            onPageSettled: onPageSettled,
            onCenterTap: onCenterTap,
            onRequestNextChapter: onRequestNextChapter,
            onRequestPreviousChapter: onRequestPreviousChapter,
            controller: controller,
          ),
        ),
      ),
    ),
  );
}


Future<void> tapOrigin(WidgetTester tester, double dx, double dy) async {
  final Offset origin = tester.getTopLeft(find.byType(ReaderPageView));
  await tester.tapAt(origin + Offset(dx, dy));
}

void main() {
  // 300×240、字号 10/行高 2.0（行高 20）→ 每页约 12 行 ≈ 360 字
  // 点击一律以组件原点为基准（tapAt 是全局坐标，组件居中在 800×600 里）
  final List<String> chapters = [
    '短句。',
    '风' * 1000,
  ];

  testWidgets('三区点击：右 30% 翻下一页、左 30% 翻上一页', (tester) async {
    int settled = -1;
    final controller = ReaderPageViewController();
    await tester.pumpWidget(_host(
      paragraphs: chapters,
      onPageSettled: (p) => settled = p,
      controller: controller,
    ));
    await tester.pumpAndSettle();

    // 右侧 30% → 下一页
    await tapOrigin(tester, 270, 120);
    await tester.pumpAndSettle();
    expect(settled, 1);

    // 左侧 30% → 上一页
    await tapOrigin(tester, 30, 120);
    await tester.pumpAndSettle();
    expect(settled, 0);
  });

  testWidgets('中间点击：呼出菜单回调（不翻页）', (tester) async {
    int centerTaps = 0;
    int settled = -1;
    await tester.pumpWidget(_host(
      paragraphs: chapters,
      onCenterTap: () => centerTaps++,
      onPageSettled: (p) => settled = p,
    ));
    await tester.pumpAndSettle();
    await tapOrigin(tester, 150, 120);
    await tester.pumpAndSettle();
    expect(centerTaps, 1);
    expect(settled, 0); // 页码未变
  });

  testWidgets('末页再向右 → 触发切下一章回调', (tester) async {
    int nextChapterRequests = 0;
    await tester.pumpWidget(_host(
      paragraphs: chapters,
      onRequestNextChapter: () => nextChapterRequests++,
    ));
    await tester.pumpAndSettle();
    // 连续翻页：4 页 → 4 次翻页后第 5 次越界触发切章
    for (int i = 0; i < 5; i++) {
      await tapOrigin(tester, 270, 120);
      await tester.pumpAndSettle();
    }
    expect(nextChapterRequests, greaterThanOrEqualTo(1));
  });

  testWidgets('首页再向左 → 触发切上一章回调', (tester) async {
    int prevChapterRequests = 0;
    await tester.pumpWidget(_host(
      paragraphs: chapters,
      onRequestPreviousChapter: () => prevChapterRequests++,
    ));
    await tester.pumpAndSettle();
    await tapOrigin(tester, 30, 120);
    await tester.pumpAndSettle();
    expect(prevChapterRequests, 1);
  });

  testWidgets('锚点恢复：paragraphIndex+ratio 定位到含该位置的页', (tester) async {
    final controller = ReaderPageViewController();
    await tester.pumpWidget(_host(
      paragraphs: chapters,
      initialAnchor: const ReadingAnchor(
        chapterUrl: 'ch-1',
        paragraphIndex: 1,
        paragraphRatio: 0.5,
      ),
      controller: controller,
    ));
    await tester.pumpAndSettle();
    // 1000 字段落中点应在第 2 页以后（第 1 页只有短句 + 部分长段开头）
    expect(controller.pageCount, greaterThanOrEqualTo(2));
    expect(controller.currentPage, greaterThanOrEqualTo(1));
    // 锚点写回：同一位置往返一致（比例仍在合理区间）
    final anchor = controller.currentAnchor('ch-1');
    expect(anchor, isNotNull);
    expect(anchor!.paragraphIndex, 1);
    // 锚点 = 当前页首位置（页粒度）：比率落在中点前后一页内
    expect(anchor.paragraphRatio, inExclusiveRange(0.1, 0.55));
  });

  testWidgets('无动画模式（none）：点击立即换页', (tester) async {
    int settled = -1;
    await tester.pumpWidget(_host(
      paragraphs: chapters,
      settings: const ReaderDisplaySettings(
        fontSize: 10,
        lineHeight: 2.0,
        letterSpacingEm: 0,
        indent: false,
        pageMode: ReaderPageMode.none,
      ),
      onPageSettled: (p) => settled = p,
    ));
    await tester.pumpAndSettle();
    await tapOrigin(tester, 270, 120);
    await tester.pump(); // 无动画：一帧即落
    await tester.pumpAndSettle();
    expect(settled, 1);
  });

  testWidgets('拖拽跟手翻页：越过 1/4 提交，否则弹回', (tester) async {
    final controller = ReaderPageViewController();
    await tester.pumpWidget(_host(
      paragraphs: chapters,
      controller: controller,
    ));
    await tester.pumpAndSettle();

    // 拖拽 >1/4 宽度 → 提交（首段位移会被识别器当作 slop 吞掉，多给几段）
    final Offset dragOrigin = tester.getTopLeft(find.byType(ReaderPageView)) + const Offset(250, 120);
    final gesture = await tester.startGesture(dragOrigin);
    await gesture.moveBy(const Offset(-60, 0), timeStamp: const Duration(milliseconds: 60));
    await tester.pump();
    await gesture.moveBy(const Offset(-120, 0), timeStamp: const Duration(milliseconds: 100));
    await tester.pump();
    await gesture.moveBy(const Offset(-120, 0), timeStamp: const Duration(milliseconds: 140));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(controller.currentPage, 1);

    // 拖拽不足 1/4 → 弹回
    final Offset dragOrigin2 =
        tester.getTopLeft(find.byType(ReaderPageView)) + const Offset(250, 120);
    final gesture2 = await tester.startGesture(dragOrigin2);
    await gesture2.moveBy(const Offset(-20, 0), timeStamp: const Duration(milliseconds: 60));
    await gesture2.moveBy(const Offset(-20, 0), timeStamp: const Duration(milliseconds: 100));
    await gesture2.up();
    await tester.pumpAndSettle();
    expect(controller.currentPage, 1);
  });

  testWidgets('空章节 → 至少一页可交互（点击中间不抛异常）', (tester) async {
    await tester.pumpWidget(_host(paragraphs: const []));
    await tester.pumpAndSettle();
    await tapOrigin(tester, 150, 120);
    await tester.pumpAndSettle();
  });

  testWidgets('视口高度变化（chrome 显隐改变系统栏余量）不回跳页首', (tester) async {
    // 回归：_hideChrome 切 immersiveSticky → MediaQuery padding 变 →
    // pageInsets 变 → contentSize 变 → 重排；重排不得回页 0。
    final controller = ReaderPageViewController();
    double height = 240;

    Widget buildHost() => MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: height,
                child: ReaderPageView(
                  rawParagraphs: chapters,
                  settings: const ReaderDisplaySettings(
                    fontSize: 10,
                    lineHeight: 2.0,
                    letterSpacingEm: 0,
                    indent: false,
                  ),
                  palette: ReaderBackground.paper,
                  pageInsets: EdgeInsets.zero,
                  chapterKey: 'ch-1',
                  onPagesReady: (_) {},
                  controller: controller,
                ),
              ),
            ),
          ),
        );

    await tester.pumpWidget(buildHost());
    await tester.pumpAndSettle();
    await tapOrigin(tester, 270, 120);
    await tester.pumpAndSettle();
    expect(controller.currentPage, 1);

    // 视口变高（同章重排）：保持当前页首行，不回页 0
    height = 300;
    await tester.pumpWidget(buildHost());
    await tester.pumpAndSettle();
    expect(controller.pageCount, greaterThanOrEqualTo(2));
    expect(controller.currentPage, greaterThanOrEqualTo(1),
        reason: '同章视口变化重排后必须保持阅读位置');
    // 视口变回：仍不回跳
    height = 240;
    await tester.pumpWidget(buildHost());
    await tester.pumpAndSettle();
    expect(controller.currentPage, greaterThanOrEqualTo(1));
  });

  testWidgets('排版参数变化（字号）重排后保持页首行，不回页 0', (tester) async {
    final controller = ReaderPageViewController();
    double fontSize = 10;
    Widget buildHost() => MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: 240,
                child: ReaderPageView(
                  rawParagraphs: chapters,
                  settings: ReaderDisplaySettings(
                    fontSize: fontSize,
                    lineHeight: 2.0,
                    letterSpacingEm: 0,
                    indent: false,
                  ),
                  palette: ReaderBackground.paper,
                  pageInsets: EdgeInsets.zero,
                  chapterKey: 'ch-1',
                  onPagesReady: (_) {},
                  controller: controller,
                ),
              ),
            ),
          ),
        );

    await tester.pumpWidget(buildHost());
    await tester.pumpAndSettle();
    await tapOrigin(tester, 270, 120);
    await tester.pumpAndSettle();
    expect(controller.currentPage, 1);

    fontSize = 12;
    await tester.pumpWidget(buildHost());
    await tester.pumpAndSettle();
    expect(controller.currentPage, greaterThanOrEqualTo(1),
        reason: '字号变化重排后保持当前页首行');
  });

  testWidgets('pageInsets 只应用一次：正文不双重缩进（防每页底部裁剪）', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 300,
            height: 240,
            child: ReaderPageView(
              rawParagraphs: const ['短句。'],
              settings: const ReaderDisplaySettings(
                fontSize: 10,
                lineHeight: 2.0,
                letterSpacingEm: 0,
                indent: false,
              ),
              palette: ReaderBackground.paper,
              pageInsets: const EdgeInsets.all(20),
              chapterKey: 'ch-inset',
              onPagesReady: (_) {},
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final pageRect = tester.getRect(find.byType(ReaderPageView));
    final textFinder = find.text('短句。');
    expect(textFinder, findsOneWidget);
    final textRect = tester.getRect(textFinder);
    // 间距 = pageInsets(20) + ParagraphWidget 内边距 8 = 28；双重应用会是 48。
    expect(textRect.left - pageRect.left, lessThan(40));
    expect(textRect.top - pageRect.top, lessThan(40));
  });
}
