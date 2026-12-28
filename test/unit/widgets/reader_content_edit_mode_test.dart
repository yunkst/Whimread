import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/providers/reader_edit_mode_provider.dart';
import 'package:novel_app/core/theme/reader_palette.dart';
import 'package:novel_app/models/chapter.dart';
import 'package:novel_app/models/reader_display_settings.dart';
import 'package:novel_app/widgets/reader/reader_chapter_segment.dart';
import 'package:novel_app/widgets/reader/reader_content_view.dart';
import 'package:novel_app/widgets/reader/reader_scroll_controller.dart';
import 'package:novel_app/widgets/reader/reader_scroll_progress.dart';

void main() {
  testWidgets('阅读器进入全文编辑模式不触发 ErrorWidget', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final segment = ReaderChapterSegment(
      chapterUrl: 'chapter-1',
      chapterTitle: '第一章',
      paragraphs: const ['第一段正文。', '第二段正文。'],
    );

    Widget build({required bool edit}) => MaterialApp(
          home: Scaffold(
            body: ReaderContentView(
              segments: [segment],
              blockStartKeys: const {},
              settings: const ReaderDisplaySettings(),
              palette: ReaderBackground.paper,
              fontSize: 18,
              isEditMode: edit,
              isAutoScrolling: false,
              onContentChanged: (_, __) {},
              scrollController: controller,
              onPointerDown: () {},
              onPointerUp: () {},
            ),
          ),
        );

    await tester.pumpWidget(build(edit: false));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(build(edit: true));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.textContaining('页面出错了'), findsNothing);
  });

  testWidgets('分页直接进入编辑时外置控制器首次挂载即装载当前章正文', (tester) async {
    final scrollController = ScrollController();
    final editController = TextEditingController();
    addTearDown(scrollController.dispose);
    addTearDown(editController.dispose);
    final segment = ReaderChapterSegment(
      chapterUrl: 'chapter-1',
      chapterTitle: '第一章',
      paragraphs: const ['第一段正文。', '第二段正文。'],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderContentView(
            segments: [segment],
            blockStartKeys: const {},
            settings: const ReaderDisplaySettings(),
            palette: ReaderBackground.paper,
            isEditMode: true,
            isAutoScrolling: false,
            onContentChanged: (_, __) {},
            scrollController: scrollController,
            fullTextController: editController,
            onPointerDown: () {},
            onPointerUp: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(editController.text, '第一段正文。\n\n第二段正文。');
    expect(find.textContaining('第一段正文。'), findsOneWidget);
  });

  testWidgets('进入编辑态只装载当前章，不残留多章拼接文本', (tester) async {
    final scrollController = ScrollController();
    final editController = TextEditingController();
    addTearDown(scrollController.dispose);
    addTearDown(editController.dispose);
    final first = ReaderChapterSegment(
      chapterUrl: 'chapter-1',
      chapterTitle: '第一章',
      paragraphs: const ['上一章正文甲。', '上一章正文乙。'],
    );
    final second = ReaderChapterSegment(
      chapterUrl: 'chapter-2',
      chapterTitle: '第二章',
      paragraphs: const ['当前章正文。'],
    );

    Widget build({required bool edit}) => MaterialApp(
          home: Scaffold(
            body: ReaderContentView(
              segments: edit ? [second] : [first, second],
              blockStartKeys: const {},
              settings: const ReaderDisplaySettings(),
              palette: ReaderBackground.paper,
              fontSize: 18,
              isEditMode: edit,
              isAutoScrolling: false,
              onContentChanged: (_, __) {},
              scrollController: scrollController,
              fullTextController: editController,
              onPointerDown: () {},
              onPointerUp: () {},
            ),
          ),
        );

    await tester.pumpWidget(build(edit: false));
    await tester.pumpAndSettle();
    await tester.pumpWidget(build(edit: true));
    await tester.pumpAndSettle();

    expect(editController.text, '当前章正文。');
    expect(editController.text, isNot(contains('上一章正文')));
  });

  testWidgets('外置编辑控制器同步保留 debounce 前最后一次输入', (tester) async {
    final scrollController = ScrollController();
    final editController = TextEditingController();
    addTearDown(scrollController.dispose);
    addTearDown(editController.dispose);
    final segment = ReaderChapterSegment(
      chapterUrl: 'chapter-1',
      chapterTitle: '第一章',
      paragraphs: const ['旧正文。'],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderContentView(
            segments: [segment],
            blockStartKeys: const {},
            settings: const ReaderDisplaySettings(),
            palette: ReaderBackground.paper,
            fontSize: 18,
            isEditMode: true,
            isAutoScrolling: false,
            onContentChanged: (_, __) {},
            scrollController: scrollController,
            fullTextController: editController,
            onPointerDown: () {},
            onPointerUp: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '最后一次输入，尚未经过 300ms。');
    // 不推进 300ms debounce：保存方直接读取外置控制器也必须拿到最新文本。
    expect(editController.text, '最后一次输入，尚未经过 300ms。');
  });

  testWidgets('真实 provider、滚动控制器和进度线切换编辑模式首帧无异常', (tester) async {
    final controller = ReaderScrollController();
    addTearDown(controller.dispose);
    final chapter = Chapter(title: '第一章', url: 'chapter-1');
    final segment = ReaderChapterSegment(
      chapterUrl: chapter.url,
      chapterTitle: chapter.title,
      paragraphs: const ['第一段正文。', '第二段正文。'],
    );
    final changes = <String>[];

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              final isEditMode = ref.watch(readerEditModeProvider);
              return Scaffold(
                body: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  child: KeyedSubtree(
                    key: const ValueKey('scroll-reader'),
                    child: Stack(
                      children: [
                        ReaderContentView(
                          segments: [segment],
                          blockStartKeys: const {},
                          settings: const ReaderDisplaySettings(),
                          palette: ReaderBackground.paper,
                          fontSize: 18,
                          isEditMode: isEditMode,
                          isAutoScrolling: false,
                          onContentChanged: (_, content) =>
                              changes.add(content),
                          scrollController: controller,
                          onPointerDown: () {},
                          onPointerUp: () {},
                        ),
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: ReaderScrollProgress(
                            controller: controller,
                            color: Colors.amber,
                            trackColor: Colors.grey,
                          ),
                        ),
                        Positioned(
                          top: 0,
                          left: 0,
                          child: isEditMode
                              ? IconButton(
                                  tooltip: '完成编辑并保存',
                                  onPressed: () => ref
                                      .read(readerEditModeProvider.notifier)
                                      .setEnabled(false),
                                  icon: const Icon(Icons.check),
                                )
                              : IconButton(
                                  tooltip: '进入编辑模式',
                                  onPressed: () => ref
                                      .read(readerEditModeProvider.notifier)
                                      .setEnabled(true),
                                  icon: const Icon(Icons.edit),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(ListView), findsOneWidget);

    // 必须检查点击后的首帧：旧实现只在 AnimatedBuilder 重建进度线时抛异常。
    await tester.tap(find.byTooltip('进入编辑模式'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.textContaining('页面出错了'), findsNothing);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.enterText(find.byType(TextField), '修改后的正文。');
    await tester.tap(find.byTooltip('完成编辑并保存'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(TextField), findsNothing);
    expect(changes, isNotEmpty);
    expect(changes, everyElement('修改后的正文。'));
    expect(find.textContaining('页面出错了'), findsNothing);
  });
}
