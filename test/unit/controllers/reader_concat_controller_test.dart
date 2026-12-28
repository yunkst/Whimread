import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/controllers/reader_concat_controller.dart';
import 'package:novel_app/core/providers/reader_state_providers.dart';
import 'package:novel_app/core/interfaces/repositories/i_novel_repository.dart';
import 'package:novel_app/core/theme/reader_palette.dart';
import 'package:novel_app/models/chapter.dart';
import 'package:novel_app/models/reading_anchor.dart';
import 'package:novel_app/models/reader_display_settings.dart';
import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/widgets/reader/reader_chapter_segment.dart';
import 'package:novel_app/widgets/reader/reader_content_view.dart';
import 'package:novel_app/widgets/reader/reader_scroll_controller.dart';

List<Chapter> _chapters(int count) => List.generate(
      count,
      (index) => Chapter(
        title: '第 ${index + 1} 章',
        url: 'chapter-${index + 1}',
        chapterIndex: index,
      ),
    );

class _FakeNovelRepository implements INovelRepository {
  final anchors = <ReadingAnchor>[];

  @override
  Future<int> updateLastReadAnchor(
      String novelUrl, ReadingAnchor anchor) async {
    anchors.add(anchor);
    return 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _Harness {
  _Harness({required this.chapters, required this.currentChapter}) {
    controller = ReaderConcatController(
      scrollController: scrollController,
      isEditMode: () => false,
      writeAnchor: (anchor) async {
        await repository.updateLastReadAnchor('novel-1', anchor);
      },
      isMounted: () => mounted,
      setState: (fn) {
        rebuildCount++;
        fn();
      },
      currentChapter: () => currentChapter,
      chapters: () => chapters,
      loadBlockContent: (chapter) async {
        loaded.add(chapter);
        final result = contents[chapter.url];
        if (result is Future<String>) return result;
        if (result is Object && result is! String) throw result;
        return result as String? ?? '${chapter.title}正文';
      },
      onCurrentChapterDetected: detected.add,
      onAppendApplied: () => appendApplied++,
      measureBlockHeight: (block) {
        measured.add(block);
        return blockHeight;
      },
    );
  }

  final List<Chapter> chapters;
  Chapter currentChapter;
  final contents = <String, Object>{};
  final loaded = <Chapter>[];
  final measured = <ReaderChapterBlock>[];
  final detected = <Chapter>[];
  final repository = _FakeNovelRepository();
  final scrollController = ReaderScrollController();
  late final ReaderConcatController controller;
  bool mounted = true;
  double blockHeight = 240;
  int rebuildCount = 0;
  int appendApplied = 0;

  void sync([String? content]) {
    controller.syncCurrentBlockFrom(ChapterContentState(
      currentChapter: currentChapter,
      content: content ??
          contents[currentChapter.url] as String? ??
          '${currentChapter.title}正文',
    ));
  }

  void resetTo(Chapter chapter) {
    controller.resetForNavigation();
    currentChapter = chapter;
    sync();
  }
}

void _controllerTest(
    String description, Future<void> Function(WidgetTester) body) {
  testWidgets(description, (tester) async {
    try {
      await body(tester);
    } finally {
      LoggerService.resetForTesting();
    }
  });
}

Future<void> _pumpConcatContent(
  WidgetTester tester,
  _Harness harness, {
  ReaderDisplaySettings settings = const ReaderDisplaySettings(),
}) async {
  for (final block in harness.controller.blocks) {
    harness.controller.registerStartKey(block.chapter.url);
  }
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: ReaderContentView(
        segments: [
          for (final block in harness.controller.blocks)
            ReaderChapterSegment(
              chapterUrl: block.chapter.url,
              chapterTitle: block.chapter.title,
              paragraphs: block.paragraphs,
            ),
        ],
        blockStartKeys: harness.controller.blockStartKeys,
        settings: settings,
        palette: ReaderBackground.paper,
        isEditMode: false,
        isAutoScrolling: false,
        onContentChanged: (_, __) {},
        scrollController: harness.scrollController,
        onPointerDown: () {},
        onPointerUp: () {},
      ),
    ),
  ));
  await tester.pumpAndSettle();
  harness.controller.openAnchorTracking();
  harness.controller.handleScrollChanged();
  await tester.pump();
}

void _expectGeometrySeeded(_Harness harness) {
  expect(harness.controller.cachedBlockHeightCount, greaterThan(0));
  expect(harness.controller.cachedBlockStartOffsetCount, greaterThan(0));
  expect(harness.controller.hasFullyMeasuredChapter, isTrue);
}

void _expectGeometryCleared(_Harness harness, {String? reason}) {
  expect(harness.controller.cachedBlockHeightCount, 0, reason: reason);
  expect(harness.controller.cachedBlockStartOffsetCount, 0, reason: reason);
  expect(harness.controller.hasFullyMeasuredChapter, isFalse, reason: reason);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(LoggerService.resetForTesting);
  tearDown(LoggerService.resetForTesting);

  _controllerTest('syncCurrentBlockFrom 忽略无效状态并保持同章幂等', (tester) async {
    final chapters = _chapters(2);
    final harness =
        _Harness(chapters: chapters, currentChapter: chapters.first);

    harness.controller.syncCurrentBlockFrom(const ChapterContentState());
    harness.controller.syncCurrentBlockFrom(ChapterContentState(
      currentChapter: chapters.first,
      content: '正文',
      isLoading: true,
    ));
    harness.controller.syncCurrentBlockFrom(ChapterContentState(
      currentChapter: chapters.last,
      content: '正文',
    ));
    harness.controller.syncCurrentBlockFrom(ChapterContentState(
      currentChapter: chapters.first,
      content: '   ',
    ));
    expect(harness.controller.blocks, isEmpty);

    harness.sync('第一段\n\n第二段');
    expect(harness.controller.blocks.single.paragraphs, ['第一段', '第二段']);
    harness.sync('第一段\n\n第二段');
    expect(harness.controller.blocks, hasLength(1));
    expect(harness.controller.rawContentOf(chapters.first.url), '第一段\n\n第二段');

    harness.sync('更新后的正文');
    expect(harness.controller.blocks, hasLength(1));
    expect(harness.controller.blocks.single.paragraphs, ['更新后的正文']);
    expect(harness.controller.rawContentOf(chapters.first.url), '更新后的正文');
    await tester.pump();
  });

  _controllerTest('导航重置后旧拼接成功不得落地', (tester) async {
    final chapters = _chapters(4);
    final harness = _Harness(chapters: chapters, currentChapter: chapters[1]);
    final pending = Completer<String>();
    harness.contents[chapters[2].url] = pending.future;
    harness.sync();

    final appending = harness.controller.appendNextChapter();
    expect(harness.controller.concatDirection, ReaderConcatDirection.next);
    harness.resetTo(chapters[3]);
    pending.complete('旧第三章正文');
    await appending;
    await tester.pump();

    expect(
        harness.controller.blocks.map((b) => b.chapter.url), [chapters[3].url]);
    expect(harness.controller.concatDirection, ReaderConcatDirection.none);
    expect(harness.detected, isEmpty);
  });

  _controllerTest('导航重置后旧拼接失败不得污染新会话', (tester) async {
    final chapters = _chapters(5);
    final harness = _Harness(chapters: chapters, currentChapter: chapters[1]);
    final pending = Completer<String>();
    harness.contents[chapters[2].url] = pending.future;
    harness.sync();

    final appending = harness.controller.appendNextChapter();
    harness.resetTo(chapters[3]);
    pending.completeError(StateError('old load failed'));
    await appending;
    await tester.pump();

    expect(harness.controller.nextConcatFailed, isFalse);
    expect(harness.controller.prevConcatFailed, isFalse);
    expect(
        harness.controller.blocks.map((b) => b.chapter.url), [chapters[3].url]);

    // 旧失败不得更新新会话冷却时间，否则下一次普通拼接会被错误抑制。
    await harness.controller.appendNextChapter();
    expect(harness.loaded.map((chapter) => chapter.url),
        [chapters[2].url, chapters[4].url]);
    await tester.pump();
  });

  _controllerTest('旧请求结束不得清掉新会话正在进行的方向', (tester) async {
    final chapters = _chapters(5);
    final harness = _Harness(chapters: chapters, currentChapter: chapters[1]);
    final oldPending = Completer<String>();
    final newPending = Completer<String>();
    harness.contents[chapters[2].url] = oldPending.future;
    harness.contents[chapters[4].url] = newPending.future;
    harness.sync();

    final oldAppend = harness.controller.appendNextChapter();
    harness.resetTo(chapters[3]);
    final newAppend = harness.controller.appendNextChapter();
    expect(harness.controller.concatDirection, ReaderConcatDirection.next);

    oldPending.completeError(StateError('old load failed'));
    await oldAppend;
    expect(harness.controller.concatDirection, ReaderConcatDirection.next);
    expect(
        harness.controller.blocks.map((b) => b.chapter.url), [chapters[3].url]);

    newPending.complete('新第五章正文');
    await newAppend;
    await tester.pump();
    expect(harness.controller.concatDirection, ReaderConcatDirection.none);
    expect(harness.controller.blocks.map((b) => b.chapter.url),
        [chapters[3].url, chapters[4].url]);
  });

  _controllerTest('拼接方向互斥，结束后恢复 none', (tester) async {
    final chapters = _chapters(3);
    final harness =
        _Harness(chapters: chapters, currentChapter: chapters.first);
    final pending = Completer<String>();
    harness.contents[chapters[1].url] = pending.future;
    harness.sync();

    final appending = harness.controller.appendNextChapter();
    await harness.controller.prependPreviousChapter();
    await harness.controller.appendNextChapter();
    expect(harness.loaded.map((c) => c.url), [chapters[1].url]);

    pending.complete('第二章正文');
    await appending;
    await tester.pump();
    expect(harness.controller.blocks.map((b) => b.chapter.url),
        [chapters[0].url, chapters[1].url]);
    expect(harness.controller.concatDirection, ReaderConcatDirection.none);
  });

  _controllerTest('append 失败标记可清除，force 可重试', (tester) async {
    await tester.pumpWidget(const SizedBox());
    final chapters = _chapters(2);
    final harness =
        _Harness(chapters: chapters, currentChapter: chapters.first);
    harness.contents[chapters[1].url] = StateError('load failed');
    harness.sync();

    await harness.controller.appendNextChapter();
    expect(harness.controller.nextConcatFailed, isTrue);
    expect(harness.controller.blocks, hasLength(1));
    expect(harness.controller.concatDirection, ReaderConcatDirection.none);

    harness.controller.clearNextConcatFailure();
    expect(harness.controller.nextConcatFailed, isFalse);
    harness.contents[chapters[1].url] = '第二章正文';
    await harness.controller.appendNextChapter(force: true);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(harness.controller.blocks, hasLength(2));
    expect(harness.controller.nextConcatFailed, isFalse);
    expect(harness.appendApplied, 1);
  });

  _controllerTest('prepend 先测高再插入，失败标记独立', (tester) async {
    final chapters = _chapters(2);
    final harness = _Harness(chapters: chapters, currentChapter: chapters.last);
    harness.sync();

    await harness.controller.prependPreviousChapter();
    expect(harness.loaded.single.url, chapters.first.url);
    expect(harness.measured.single.chapter.url, chapters.first.url);
    expect(harness.controller.blocks.map((b) => b.chapter.url),
        [chapters[0].url, chapters[1].url]);

    harness.resetTo(chapters.last);
    harness.contents[chapters.first.url] = StateError('load failed');
    await harness.controller.prependPreviousChapter(force: true);
    expect(harness.controller.prevConcatFailed, isTrue);
    expect(harness.controller.nextConcatFailed, isFalse);
    harness.controller.clearPrevConcatFailure();
    expect(harness.controller.prevConcatFailed, isFalse);
    await tester.pump();
  });

  _controllerTest('首尾章与重复章不触发加载', (tester) async {
    final chapters = _chapters(2);
    final harness =
        _Harness(chapters: chapters, currentChapter: chapters.first);
    harness.sync();

    await harness.controller.prependPreviousChapter(force: true);
    expect(harness.loaded, isEmpty);
    await harness.controller.appendNextChapter(force: true);
    expect(harness.loaded, hasLength(1));
    await harness.controller.appendNextChapter(force: true);
    expect(harness.loaded, hasLength(1));

    harness.resetTo(chapters.last);
    await harness.controller.appendNextChapter(force: true);
    expect(harness.loaded, hasLength(1));
    await tester.pump();
  });

  _controllerTest('冷却仅抑制普通拼接，force 可绕过', (tester) async {
    final chapters = _chapters(3);
    final harness =
        _Harness(chapters: chapters, currentChapter: chapters.first);
    harness.sync();

    await harness.controller.appendNextChapter();
    await harness.controller.appendNextChapter();
    expect(harness.loaded, hasLength(1));

    await harness.controller.appendNextChapter(force: true);
    expect(
        harness.loaded.map((c) => c.url), [chapters[1].url, chapters[2].url]);
    await tester.pump();
  });

  _controllerTest('reset 清空块、起点 key、失败态与锚点窗口', (tester) async {
    final chapters = _chapters(2);
    final harness =
        _Harness(chapters: chapters, currentChapter: chapters.first);
    harness.sync();
    harness.controller.registerStartKey(chapters.first.url);
    harness.controller.openAnchorTracking();
    harness.controller.clearNextConcatFailure();

    harness.controller.resetForNavigation();

    expect(harness.controller.blocks, isEmpty);
    expect(harness.controller.blockStartKeys, isEmpty);
    expect(harness.controller.anchorTrackingOpen, isFalse);
    expect(harness.controller.lastReadingAnchor, isNull);
    expect(harness.controller.prevConcatFailed, isFalse);
    expect(harness.controller.nextConcatFailed, isFalse);
    await tester.pump();
  });

  _controllerTest('尾部超窗块被回收且不影响前窗', (tester) async {
    final chapters = _chapters(8);
    final harness = _Harness(chapters: chapters, currentChapter: chapters[3]);
    for (final chapter in chapters) {
      harness.currentChapter = chapter;
      harness.sync('${chapter.title}正文');
      if (chapter != chapters.last) {
        harness.contents[chapters[chapter.chapterIndex! + 1].url] =
            '${chapters[chapter.chapterIndex! + 1].title}正文';
        await harness.controller.appendNextChapter(force: true);
      }
    }
    harness.currentChapter = chapters[3];
    expect(harness.controller.blocks, hasLength(8));

    harness.controller.trimDistantBlocks();

    expect(harness.controller.blocks.map((b) => b.chapter.url),
        chapters.take(7).map((c) => c.url));
    expect(harness.controller.blockStartKeys.containsKey(chapters.last.url),
        isFalse);
    await tester.pump();
  });

  _controllerTest('相同 layoutKey 不清几何，完整字段变化全部失效', (tester) async {
    final chapters = _chapters(2);
    final harness =
        _Harness(chapters: chapters, currentChapter: chapters.first);
    harness.sync('第一段正文。\n第二段正文。');
    await harness.controller.appendNextChapter(force: true);
    const base = ReaderDisplaySettings();
    harness.controller.invalidateGeometryForLayout(base.layoutKey);
    await _pumpConcatContent(tester, harness, settings: base);
    _expectGeometrySeeded(harness);

    harness.controller.invalidateGeometryForLayout(base.layoutKey);
    _expectGeometrySeeded(harness);

    final variants = <ReaderDisplaySettings>[
      base.copyWith(fontSize: 20),
      base.copyWith(lineHeight: 2.2),
      base.copyWith(letterSpacingEm: 0.06),
      base.copyWith(pageMargin: 34),
      base.copyWith(fontFamily: ReaderFontFamily.sans),
      base.copyWith(align: ReaderTextAlign.left),
      base.copyWith(bold: true),
      base.copyWith(indent: false),
    ];

    for (final variant in variants) {
      harness.controller.invalidateGeometryForLayout(variant.layoutKey);
      _expectGeometryCleared(harness, reason: variant.layoutKey);

      // 回到基准键后重新采样，验证下一个字段同样触发失效。
      harness.controller.invalidateGeometryForLayout(base.layoutKey);
      await _pumpConcatContent(tester, harness, settings: base);
      _expectGeometrySeeded(harness);
    }

    final nonLayoutChange = base.copyWith(
      contentMode: ReaderContentMode.scroll,
      pageTurnAnimation: ReaderPageTurnAnimation.slide,
      background: ReaderBackground.night,
    );
    expect(nonLayoutChange.layoutKey, base.layoutKey);
    harness.controller.invalidateGeometryForLayout(nonLayoutChange.layoutKey);
    _expectGeometrySeeded(harness);
  });
}
