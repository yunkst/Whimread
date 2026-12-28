import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/interfaces/repositories/i_chapter_repository.dart';
import 'package:novel_app/core/interfaces/repositories/i_novel_repository.dart';
import 'package:novel_app/core/interfaces/repositories/i_reader_bookmark_repository.dart';
import 'package:novel_app/core/interfaces/repositories/i_reader_mark_repository.dart';
import 'package:novel_app/core/providers/bookshelf_mutation_provider.dart';
import 'package:novel_app/core/providers/chapter_mutation_provider.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/core/providers/reader_settings_state.dart';
import 'package:novel_app/core/providers/reading_context_providers.dart';
import 'package:novel_app/core/providers/reader_state_providers.dart';
import 'package:novel_app/core/providers/services/network_service_providers.dart';
import 'package:novel_app/core/providers/side_story_providers.dart';
import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/models/chapter.dart';
import 'package:novel_app/models/novel.dart';
import 'package:novel_app/models/reader_bookmark.dart';
import 'package:novel_app/models/reader_display_settings.dart';
import 'package:novel_app/models/reader_preferences.dart';
import 'package:novel_app/models/reader_mark.dart';
import 'package:novel_app/models/reading_anchor.dart';
import 'package:novel_app/screens/reader_screen.dart';
import 'package:novel_app/services/headless_webview_content_service.dart';
import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/services/preload_service.dart';
import 'package:novel_app/widgets/reader/reader_content_view.dart';
import 'package:novel_app/widgets/reader/reader_bottom_bar.dart';
import 'package:novel_app/widgets/reader/reader_page_view.dart';
import 'package:novel_app/widgets/reader/reader_toc_drawer.dart';
import 'package:novel_app/widgets/paragraph_widget.dart';
import 'package:novel_app/widgets/reader/reader_shell.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' show DatabaseExecutor;

Novel _novel() => Novel(title: '测试小说', author: '作者', url: 'novel-1');

List<Chapter> _chapters() => [
      Chapter(title: '第一章', url: 'chapter-1', chapterIndex: 0, isCached: true),
      Chapter(title: '第二章', url: 'chapter-2', chapterIndex: 1, isCached: true),
    ];

String _content(int chapter) => List.generate(
      40,
      (index) => '第 $chapter 章第 ${index + 1} 段。雾港的雨停了，林舟沿着灯火走向港口，寻找失踪船只留下的线索。',
    ).join('\n\n');

class _FakeChapterRepository implements IChapterRepository {
  final requested = <String>[];

  @override
  Future<String?> getCachedChapter(String chapterUrl) async {
    requested.add(chapterUrl);
    return switch (chapterUrl) {
      'chapter-1' => _content(1),
      'chapter-2' => _content(2),
      _ => null,
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _UnusedHeadlessService implements HeadlessWebViewContentService {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakePreloadService implements PreloadService {
  int pauseCount = 0;
  int resumeCount = 0;
  final enqueued = <({String novelUrl, List<String> urls, int currentIndex})>[];

  @override
  void pause() => pauseCount++;

  @override
  void resume() => resumeCount++;

  @override
  Future<void> enqueueTasks({
    required String novelUrl,
    required String novelTitle,
    required List<String> chapterUrls,
    required int currentIndex,
  }) async {
    enqueued.add(
        (novelUrl: novelUrl, urls: chapterUrls, currentIndex: currentIndex));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeChapterMutation extends ChapterMutation {
  static final read = <String>[];
  static final updates = <String>[];
  static bool failUpdates = false;

  @override
  Future<int> updateChapterContent(
    String chapterUrl,
    String content, {
    required String novelUrl,
    String source = 'edit',
  }) async {
    if (failUpdates) throw StateError('save failed');
    updates.add(content);
    return 1;
  }

  @override
  Future<void> markChapterAsRead(String novelUrl, String chapterUrl) async {
    read.add(chapterUrl);
  }

  @override
  Future<int> cacheChapter(
          String novelUrl, Chapter chapter, String content) async =>
      1;
}

class _FakeBookshelfMutation extends BookshelfMutation {
  static final progress = <({String novelUrl, int chapterIndex})>[];

  @override
  Future<void> updateReadProgress(String novelUrl, int chapterIndex) async {
    progress.add((novelUrl: novelUrl, chapterIndex: chapterIndex));
  }
}

class _FakeNovelRepository implements INovelRepository {
  final anchors = <ReadingAnchor>[];
  ReadingAnchor? lastReadAnchor;
  Completer<ReadingAnchor?>? anchorRead;

  @override
  Future<ReadingAnchor?> getLastReadAnchor(String novelUrl) async {
    if (anchorRead != null) return anchorRead!.future;
    return lastReadAnchor;
  }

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

class _FakeMarkRepository implements IReaderMarkRepository {
  @override
  Future<List<ReaderMark>> getForChapter(String chapterUrl) async => [];

  @override
  Future<List<ReaderMark>> getForNovel(String novelUrl) async => [];

  @override
  Future<int> deleteSnapshotForChapter(
    String chapterUrl,
    List<ReaderMark> snapshot, {
    DatabaseExecutor? executor,
  }) async =>
      0;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeBookmarkRepository implements IReaderBookmarkRepository {
  ReaderBookmark? current;

  @override
  Future<ReaderBookmark?> getForChapter(
          String novelUrl, String chapterUrl) async =>
      current?.chapterUrl == chapterUrl ? current : null;

  @override
  Future<List<ReaderBookmark>> getForNovel(String novelUrl) async =>
      current == null ? [] : [current!];

  @override
  Future<int> upsert(ReaderBookmark bookmark) async {
    current = bookmark;
    return 1;
  }

  @override
  Future<int> deleteForChapter(String novelUrl, String chapterUrl,
      {DatabaseExecutor? executor}) async {
    current = null;
    return 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeReaderSettings extends ReaderSettingsStateNotifier {
  _FakeReaderSettings(this.preferences);

  final ReaderPreferences preferences;

  @override
  Future<ReaderSettingsState> build() async =>
      ReaderSettingsState(preferences: preferences);
}

class _Harness {
  _Harness({
    ReaderPreferences preferences = const ReaderPreferences(
      display: ReaderDisplaySettings(
        contentMode: ReaderContentMode.scroll,
      ),
    ),
  }) {
    container = ProviderContainer(overrides: [
      chapterRepositoryProvider.overrideWithValue(_FakeChapterRepository()),
      headlessWebViewContentServiceProvider
          .overrideWithValue(_UnusedHeadlessService()),
      preloadServiceProvider.overrideWithValue(preload),
      chapterMutationProvider.overrideWith(_FakeChapterMutation.new),
      bookshelfMutationProvider.overrideWith(_FakeBookshelfMutation.new),
      novelRepositoryProvider.overrideWithValue(novelRepository),
      readerMarkRepositoryProvider.overrideWithValue(marks),
      readerBookmarkRepositoryProvider.overrideWithValue(bookmarks),
      sideStoryCountsProvider('novel-1').overrideWith((ref) async => const {}),
      readerSettingsStateNotifierProvider
          .overrideWith(() => _FakeReaderSettings(preferences)),
    ]);
  }

  final preload = _FakePreloadService();
  final novelRepository = _FakeNovelRepository();
  final marks = _FakeMarkRepository();
  final bookmarks = _FakeBookmarkRepository();
  late final ProviderContainer container;

  Future<void> pump(WidgetTester tester,
      {bool settle = true, int chapterIndex = 0}) async {
    final novel = _novel();
    final chapters = _chapters();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(
            extensions: const <ThemeExtension<dynamic>>[AppColors.light],
          ),
          home: ReaderScreen(
              novel: novel,
              chapter: chapters[chapterIndex],
              chapters: chapters),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }
}

void _readerTest(String description, Future<void> Function(WidgetTester) body) {
  testWidgets(description, (tester) async {
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox());
      LoggerService.resetForTesting();
    }
  });
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LoggerService.resetForTesting();
    _FakeChapterMutation.read.clear();
    _FakeChapterMutation.updates.clear();
    _FakeChapterMutation.failUpdates = false;
    _FakeBookshelfMutation.progress.clear();
  });
  tearDown(LoggerService.resetForTesting);

  _readerTest('滚动模式首屏加载正文、上下文与预加载接线', (tester) async {
    final harness = _Harness();
    addTearDown(harness.container.dispose);
    await harness.pump(tester);

    expect(find.byType(ReaderContentView), findsOneWidget);
    expect(find.textContaining('第 1 章第 1 段'), findsOneWidget);
    expect(_FakeChapterMutation.read, ['chapter-1']);
    expect(harness.preload.pauseCount, greaterThan(0));
    expect(harness.preload.resumeCount, harness.preload.pauseCount);
    expect(harness.preload.enqueued.single.currentIndex, 0);
    expect(harness.preload.enqueued.single.urls, ['chapter-1', 'chapter-2']);
    final context = harness.container.read(readingContextProvider);
    expect(context.novelUrl, 'novel-1');
    expect(context.chapterUrl, 'chapter-1');
  });

  _readerTest('阅读器首帧不展示上一章遗留的空内容错误', (tester) async {
    final harness = _Harness();
    addTearDown(harness.container.dispose);
    var firstFrameEmptyError = false;
    var observed = false;
    void observeFirstFrame(Duration _) {
      if (observed) return;
      observed = true;
      firstFrameEmptyError =
          find.textContaining('章节内容为空').evaluate().isNotEmpty;
    }

    tester.binding.addPersistentFrameCallback(observeFirstFrame);
    await harness.pump(tester, settle: false);
    await tester.pumpAndSettle();

    expect(firstFrameEmptyError, isFalse);
    expect(find.textContaining('第 1 章第 1 段'), findsOneWidget);
  });

  _readerTest('阅读器首帧不展示上一章遗留正文', (tester) async {
    final harness = _Harness();
    addTearDown(harness.container.dispose);
    final contentNotifier =
        harness.container.read(chapterContentStateNotifierProvider.notifier);
    contentNotifier.setCurrentContext(
      Chapter(title: '旧章', url: 'old-chapter', chapterIndex: 9),
      _novel(),
    );
    contentNotifier.setContent('第 9 章遗留正文，不应在新阅读器首帧出现。');
    contentNotifier.setLoading(false);

    var firstFrameStaleContent = false;
    var observed = false;
    void observeFirstFrame(Duration _) {
      if (observed) return;
      observed = true;
      firstFrameStaleContent =
          find.textContaining('第 9 章遗留正文').evaluate().isNotEmpty;
    }

    tester.binding.addPersistentFrameCallback(observeFirstFrame);
    await harness.pump(tester, settle: false);
    await tester.pumpAndSettle();

    expect(firstFrameStaleContent, isFalse);
    expect(find.textContaining('第 1 章第 1 段'), findsOneWidget);
  });

  _readerTest('下一章切换更新正文、上下文与已读状态', (tester) async {
    final harness = _Harness();
    addTearDown(harness.container.dispose);
    await harness.pump(tester);

    await tester.drag(find.byType(Slider), const Offset(600, 0));
    await tester.pumpAndSettle();

    expect(find.textContaining('第 2 章第 1 段'), findsOneWidget);
    expect(
        harness.container.read(readingContextProvider).chapterUrl, 'chapter-2');
    expect(harness.preload.enqueued.last.currentIndex, 1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(_FakeChapterMutation.read, contains('chapter-2'));
  });

  _readerTest('书签按钮连续切换调用 upsert 与 delete', (tester) async {
    final harness = _Harness();
    addTearDown(harness.container.dispose);
    await harness.pump(tester);

    await tester.tap(find.byTooltip('更多功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加 / 移除书签'));
    await tester.pumpAndSettle();
    expect(harness.bookmarks.current?.chapterUrl, 'chapter-1');

    await tester.tap(find.byTooltip('更多功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加 / 移除书签'));
    await tester.pumpAndSettle();
    expect(harness.bookmarks.current, isNull);
  });

  for (final (
        String name,
        ReaderContentMode contentMode,
        ReaderPageTurnAnimation animation
      ) in const [
    ('滚动', ReaderContentMode.scroll, ReaderPageTurnAnimation.cover),
    ('覆盖', ReaderContentMode.paged, ReaderPageTurnAnimation.cover),
    ('平移', ReaderContentMode.paged, ReaderPageTurnAnimation.slide),
    ('无动画', ReaderContentMode.paged, ReaderPageTurnAnimation.none),
  ]) {
    _readerTest('$name模式使用统一外壳、顶栏、底栏与设置入口', (tester) async {
      final harness = _Harness(
        preferences: ReaderPreferences(
          display: ReaderDisplaySettings(
            contentMode: contentMode,
            pageTurnAnimation: animation,
          ),
        ),
      );
      addTearDown(harness.container.dispose);
      await harness.pump(tester);

      expect(find.byType(ReaderShell), findsOneWidget);
      expect(find.byType(ReaderTopBar), findsOneWidget);
      expect(find.byType(ReaderBottomBar), findsOneWidget);
      expect(find.byTooltip('更多功能'), findsOneWidget);
      expect(find.text('目录'), findsOneWidget);
      expect(find.text('设置'), findsOneWidget);
      expect(
        find.byType(ReaderContentView),
        contentMode == ReaderContentMode.scroll ? findsOneWidget : findsNothing,
      );
      expect(
        find.byType(ReaderPageView),
        contentMode == ReaderContentMode.paged ? findsOneWidget : findsNothing,
      );

      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(find.text('全局设置 · 所有书籍统一'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭阅读设置'));
      await tester.pumpAndSettle();
    });
  }

  _readerTest('编辑模式使用临时滚动 surface，退出后保留全局分页偏好', (tester) async {
    final harness = _Harness(
      preferences: const ReaderPreferences(
        display: ReaderDisplaySettings(
          contentMode: ReaderContentMode.paged,
          pageTurnAnimation: ReaderPageTurnAnimation.cover,
        ),
      ),
    );
    addTearDown(harness.container.dispose);
    await harness.pump(tester);

    await tester.tap(find.byTooltip('更多功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑模式'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    final editor = tester.widget<TextField>(find.byType(TextField));
    expect(editor.controller!.text, contains('第 1 章第 1 段'));
    expect(
      harness.container
          .read(readerSettingsStateNotifierProvider)
          .value!
          .display
          .contentMode,
      ReaderContentMode.paged,
    );

    await tester.tap(find.byTooltip('完成编辑并保存'));
    await tester.pumpAndSettle();
    expect(find.byType(ReaderPageView), findsOneWidget);
    final display = harness.container
        .read(readerSettingsStateNotifierProvider)
        .value!
        .display;
    expect(display.contentMode, ReaderContentMode.paged);
    expect(display.pageTurnAnimation, ReaderPageTurnAnimation.cover);
  });

  _readerTest('编辑保存失败保留编辑态与草稿，成功后才退出', (tester) async {
    final harness = _Harness();
    addTearDown(harness.container.dispose);
    await harness.pump(tester);

    await tester.tap(find.byTooltip('更多功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑模式'));
    await tester.pumpAndSettle();
    const draft = '这是用户尚未保存的编辑草稿。';
    await tester.enterText(find.byType(TextField), draft);

    _FakeChapterMutation.failUpdates = true;
    await tester.tap(find.byTooltip('完成编辑并保存'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        draft);

    _FakeChapterMutation.failUpdates = false;
    await tester.tap(find.byTooltip('完成编辑并保存'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(_FakeChapterMutation.updates, [draft]);
  });

  _readerTest('分页入场锚点解析前不写进度，解析后恢复目标页', (tester) async {
    final harness = _Harness(
      preferences: const ReaderPreferences(
        display: ReaderDisplaySettings(contentMode: ReaderContentMode.paged),
      ),
    );
    addTearDown(harness.container.dispose);
    final pending = Completer<ReadingAnchor?>();
    harness.novelRepository.anchorRead = pending;
    await harness.pump(tester);
    await tester.pump(const Duration(milliseconds: 700));

    expect(harness.novelRepository.anchors, isEmpty,
        reason: '入场锚点尚未解析，首帧坐标不得覆盖旧锚点');
    expect(_FakeBookshelfMutation.progress, isEmpty,
        reason: '入场锚点尚未解析，章节进度也不得提前落库');

    pending.complete(const ReadingAnchor(
      chapterUrl: 'chapter-1',
      paragraphIndex: 31,
      paragraphRatio: 0,
    ));
    await tester.pumpAndSettle();
    final visibleIndexes = tester
        .widgetList<ParagraphWidget>(find.byType(ParagraphWidget))
        .map((w) => w.index)
        .toList();
    expect(visibleIndexes, contains(31));
  });

  _readerTest('分页入场锚点未解析时退出不写首帧', (tester) async {
    final harness = _Harness(
      preferences: const ReaderPreferences(
        display: ReaderDisplaySettings(contentMode: ReaderContentMode.paged),
      ),
    );
    addTearDown(harness.container.dispose);
    final pending = Completer<ReadingAnchor?>();
    harness.novelRepository.anchorRead = pending;
    await harness.pump(tester);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    expect(harness.novelRepository.anchors, isEmpty);
    pending.complete(null);
    await tester.pump();
  });

  _readerTest('分页模式跨章后当前章、上下文与进度更新', (tester) async {
    final harness = _Harness(
      preferences: const ReaderPreferences(
        display: ReaderDisplaySettings(
          contentMode: ReaderContentMode.paged,
          pageTurnAnimation: ReaderPageTurnAnimation.cover,
        ),
      ),
    );
    addTearDown(harness.container.dispose);
    await harness.pump(tester);
    expect(find.byType(ReaderPageView), findsOneWidget);

    final rect = tester.getRect(find.byType(ReaderPageView));
    final rightPoint = Offset(rect.left + rect.width * 0.85, rect.center.dy);
    for (int i = 0;
        i < 80 &&
            harness.container.read(readingContextProvider).chapterUrl !=
                'chapter-2';
        i++) {
      await tester.tapAt(rightPoint);
      await tester.pumpAndSettle();
    }

    final context = harness.container.read(readingContextProvider);
    expect(context.chapterUrl, 'chapter-2');
    expect(context.chapterTitle, '第二章');
    final contentState =
        harness.container.read(chapterContentStateNotifierProvider);
    expect(contentState.currentChapter?.url, 'chapter-2');
    expect(contentState.content, contains('第 2 章第 1 段'));
    expect(find.textContaining('第 2 章第 1 段'), findsOneWidget);
    await tester.pump();
    expect(_FakeChapterMutation.read, contains('chapter-2'));
    expect(
      _FakeBookshelfMutation.progress.any((p) => p.chapterIndex == 1),
      isTrue,
    );
    expect(harness.preload.enqueued.last.currentIndex, 1);

    // 分页进度节流落库：跨章后锚点必须写到新章而不是旧章。
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      harness.novelRepository.anchors.any((a) => a.chapterUrl == 'chapter-2'),
      isTrue,
    );
  });

  _readerTest('分页模式入场锚点恢复定位到对应页', (tester) async {
    final harness = _Harness(
      preferences: const ReaderPreferences(
        display: ReaderDisplaySettings(
          contentMode: ReaderContentMode.paged,
          pageTurnAnimation: ReaderPageTurnAnimation.cover,
        ),
      ),
    );
    addTearDown(harness.container.dispose);
    harness.novelRepository.lastReadAnchor = const ReadingAnchor(
      chapterUrl: 'chapter-1',
      paragraphIndex: 31,
      paragraphRatio: 0,
    );
    await harness.pump(tester);

    final visibleIndexes = tester
        .widgetList<ParagraphWidget>(find.byType(ParagraphWidget))
        .map((w) => w.index)
        .toList();
    expect(visibleIndexes, contains(31));
    expect(find.byType(ReaderPageView), findsOneWidget);
  });

  _readerTest('分页模式同章书签锚点跳转到目标页', (tester) async {
    final harness = _Harness(
      preferences: const ReaderPreferences(
        display: ReaderDisplaySettings(
          contentMode: ReaderContentMode.paged,
          pageTurnAnimation: ReaderPageTurnAnimation.cover,
        ),
      ),
    );
    addTearDown(harness.container.dispose);
    harness.bookmarks.current = ReaderBookmark(
      novelUrl: 'novel-1',
      chapterUrl: 'chapter-1',
      chapterIndex: 0,
      paragraphIndex: 31,
      ratio: 0,
      chapterTitle: '第一章',
      createdAt: 0,
    );
    await harness.pump(tester);

    List<int> visibleIndexes() => tester
        .widgetList<ParagraphWidget>(find.byType(ParagraphWidget))
        .map((w) => w.index)
        .toList();
    expect(visibleIndexes(), isNot(contains(31)));

    await tester.tap(find.text('目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('书签 · 笔记'));
    await tester.pumpAndSettle();
    final bookmarkEntry = find.descendant(
      of: find.byType(ReaderTocDrawer),
      matching: find.text('第一章'),
    );
    expect(bookmarkEntry, findsOneWidget);
    await tester.tap(bookmarkEntry);
    await tester.pumpAndSettle();

    expect(visibleIndexes(), contains(31));
    expect(find.byType(ReaderPageView), findsOneWidget);
    expect(
        harness.container.read(readingContextProvider).chapterUrl, 'chapter-1');
    expect(
      harness.container.read(chapterContentStateNotifierProvider).isLoading,
      isFalse,
    );
  });
}
