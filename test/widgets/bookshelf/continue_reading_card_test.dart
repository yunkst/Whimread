import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/models/novel.dart';
import 'package:novel_app/widgets/bookshelf/continue_reading_card.dart';

Future<void> _pumpCard(
  WidgetTester tester, {
  required double width,
  required double textScale,
  String lastLine = '这是一段很长的上次阅读句子，用于验证续读卡在两倍字体和窄屏下仍然保持完整布局。',
  VoidCallback? onRead,
  VoidCallback? onOpenBookPage,
}) async {
  tester.view.physicalSize = Size(width, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final data = ContinueReadingCardData(
    novel: Novel(
      title: '很长的测试小说标题用于验证书架顶部布局与字体挤压问题',
      author: '测试作者',
      url: 'https://example.com/novel',
      lastReadChapterIndex: 1,
      lastReadTime: 1,
    ),
    chapterIndex: 1,
    chapterName: '一个非常长的章节名称用于验证眉行省略与按钮布局',
    lastLine: lastLine,
    percent: 0.33,
    totalChapters: 10000,
  );

  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        extensions: const <ThemeExtension<dynamic>>[AppColors.light],
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: ContinueReadingCard(
            data: data,
            onRead: onRead ?? () {},
            onOpenBookPage: onOpenBookPage ?? () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final width in [320.0, 360.0, 400.0]) {
    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('续读卡 ${width.toInt()}dp / ${scale}x 文字与按钮不被裁剪',
          (tester) async {
        await _pumpCard(tester, width: width, textScale: scale);

        expect(find.text('继续阅读'), findsOneWidget);
        expect(find.text('书籍详情'), findsOneWidget);
        expect(find.text('共 10000 章'), findsOneWidget);
        expect(tester.takeException(), isNull);

        final readRect = tester.getRect(find.text('继续阅读'));
        final detailRect = tester.getRect(find.text('书籍详情'));
        expect(readRect.height, greaterThan(0));
        expect(detailRect.height, greaterThan(0));

        if (width <= 320 || scale >= 1.5) {
          expect(readRect.center.dx, closeTo(detailRect.center.dx, 1));
          expect(readRect.bottom, lessThan(detailRect.top));
        }
      });
    }
  }

  testWidgets('续读卡书籍详情按钮只打开详情，不触发整卡阅读', (tester) async {
    var readCount = 0;
    var detailCount = 0;
    await _pumpCard(
      tester,
      width: 400,
      textScale: 1,
      onRead: () => readCount++,
      onOpenBookPage: () => detailCount++,
    );

    await tester.tap(find.text('书籍详情'));
    await tester.pumpAndSettle();

    expect(detailCount, 1);
    expect(readCount, 0);
  });

  testWidgets('续读卡无上次句子时仍保持按钮完整', (tester) async {
    await _pumpCard(tester, width: 320, textScale: 2, lastLine: '');

    expect(find.text('继续阅读'), findsOneWidget);
    expect(find.text('书籍详情'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
