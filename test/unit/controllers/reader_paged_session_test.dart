import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/controllers/reader_paged_book.dart';
import 'package:novel_app/controllers/reader_paged_session.dart';
import 'package:novel_app/core/providers/reader_state_providers.dart';
import 'package:novel_app/models/chapter.dart';
import 'package:novel_app/models/reading_anchor.dart';
import 'package:novel_app/models/reader_page_navigation.dart';

class _FakePageNavigation implements ReaderPageNavigation {
  ReadingAnchor? anchor;

  @override
  int get currentPage => 0;

  @override
  int get pageCount => 1;

  @override
  void jumpToAnchor(ReadingAnchor anchor, String chapterUrl) {
    this.anchor = anchor;
  }

  @override
  void jumpToPage(int page) {}

  @override
  ReadingAnchor? currentAnchor(String chapterUrl) => anchor;
}

void main() {
  testWidgets('入场锚点解析前 flush 不写首帧，解析后才落库', (tester) async {
    final chapter = Chapter(title: '第一章', url: 'chapter-1');
    final book = ReaderPagedBook(
      chapters: [chapter],
      loadChapterRaw: (_) async => '正文',
    );
    final navigation = _FakePageNavigation();
    final anchors = <ReadingAnchor>[];
    final progress = <int>[];
    final session = ReaderPagedSessionController(
      pageController: navigation,
      book: book,
      isMounted: () => true,
      setState: (fn) => fn(),
      currentChapterUrl: () => chapter.url,
      currentChapterIndex: () => 0,
      writeAnchor: (anchor) async {
        anchors.add(anchor);
      },
      updateReadProgress: (index) async {
        progress.add(index);
      },
      onHaptic: () {},
      showInfo: (_) {},
    );
    addTearDown(book.dispose);
    addTearDown(session.dispose);

    session.resolveRenderSnapshot(
      currentChapterUrl: chapter.url,
      currentChapterIndex: 0,
      contentState: ChapterContentState(
        currentChapter: chapter,
        content: '正文',
      ),
      effectiveLoading: false,
      hasContent: true,
    );
    navigation.anchor = const ReadingAnchor(
      chapterUrl: 'chapter-1',
      paragraphIndex: 0,
      paragraphRatio: 0,
    );

    session.flushPersist();
    await tester.pump();
    expect(anchors, isEmpty);
    expect(progress, isEmpty);

    session.completeEntryResolution();
    await tester.pump(const Duration(milliseconds: 600));
    expect(anchors, hasLength(1));
    expect(progress, [0]);
  });
}
