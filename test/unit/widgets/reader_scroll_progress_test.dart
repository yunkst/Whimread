import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/widgets/reader/reader_scroll_progress.dart';

void main() {
  testWidgets('滚动进度线随位置更新且轨道/进度色可区分', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final semantics = tester.ensureSemantics();
    const track = Color(0x552A2520);
    const progress = Color(0xFFB8843A);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Stack(
          children: [
            ListView.builder(
              controller: controller,
              itemExtent: 100,
              itemCount: 100,
              itemBuilder: (_, index) => Text('第 $index 段'),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ReaderScrollProgress(
                controller: controller,
                color: progress,
                trackColor: track,
              ),
            ),
          ],
        ),
      ),
    ));

    expect(find.byWidgetPredicate((w) => w is ColoredBox && w.color == track),
        findsOneWidget);
    expect(
        find.byWidgetPredicate((w) => w is ColoredBox && w.color == progress),
        findsOneWidget);

    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();

    final fraction = tester.widget<FractionallySizedBox>(
      find.byType(FractionallySizedBox),
    );
    expect(fraction.widthFactor, greaterThan(0));
    expect(fraction.widthFactor, lessThanOrEqualTo(1));
    expect(find.bySemanticsLabel('本章阅读进度'), findsOneWidget);
    semantics.dispose();
  });
}
