// ignore_for_file: lines_longer_than_80_chars

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:novel_app/controllers/reader_paged_book.dart';
import 'package:novel_app/models/chapter.dart';
import 'package:novel_app/core/theme/reader_palette.dart';
import 'package:novel_app/models/reader_display_settings.dart';

Chapter _chapter(String url, {int index = 0}) =>
    Chapter(title: '章节$url', url: url, chapterIndex: index, isCached: true);

String _content(String label) => '$label 第一段。\n\n$label 第二段。';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ReaderDisplaySettings settings = ReaderDisplaySettings(
    fontSize: 10,
    lineHeight: 2.0,
    letterSpacingEm: 0,
    indent: false,
  );
  const Size box = Size(300, 240);
  const ReaderPagedLayoutSpec layout = ReaderPagedLayoutSpec(
    settings: settings,
    contentSize: box,
    textScaler: TextScaler.noScaling,
  );

  group('ReaderPagedBook cache key', () {
    test('key 包含 chapterUrl/layoutKey/contentSize/textScaler/正文 hash', () {
      String key({
        String chapterUrl = 'ch-1',
        String content = '正文',
        ReaderDisplaySettings s = settings,
        Size size = box,
        TextScaler scaler = TextScaler.noScaling,
      }) =>
          ReaderPagedBook.cacheKeyFor(
            chapterUrl: chapterUrl,
            content: content,
            settings: s,
            contentSize: size,
            textScaler: scaler,
          );

      final base = key();
      expect(key(), base);
      expect(key(chapterUrl: 'ch-2'), isNot(base));
      expect(key(s: settings.copyWith(fontSize: 11)), isNot(base));
      expect(key(s: settings.copyWith(indent: true)), isNot(base));
      expect(key(content: '另一段正文'), isNot(base));
      expect(key(size: const Size(300, 300)), isNot(base));
      expect(key(scaler: const TextScaler.linear(1.5)), isNot(base));
      // 背景/动画不影响排版，key 保持一致。
      expect(
        key(s: settings.copyWith(background: ReaderBackground.night)),
        base,
      );
      // 正文 hash 对内容变化敏感。
      expect(ReaderPagedBook.contentHash('正文'),
          isNot(ReaderPagedBook.contentHash('正文 ')));
    });
  });

  group('预取窗口与预分页', () {
    test('切换当前章后预取前后邻居并预分页，边界章无邻居', () async {
      final chapters = [
        _chapter('ch-1', index: 0),
        _chapter('ch-2', index: 1),
        _chapter('ch-3', index: 2),
      ];
      final requested = <String>[];
      final book = ReaderPagedBook(
        chapters: chapters,
        loadChapterRaw: (chapter) async {
          requested.add(chapter.url);
          return _content(chapter.url);
        },
      );
      addTearDown(book.dispose);

      book.setCurrentChapter(chapters[1], content: _content('ch-2'));
      book.updateLayout(layout);
      await book.prefetchAdjacent();

      expect(requested.toSet(), {'ch-1', 'ch-3'});
      final prev = book.peekNeighbor(-1);
      final next = book.peekNeighbor(1);
      expect(prev, isNotNull);
      expect(next, isNotNull);
      expect(prev!.chapterIndex, 0);
      expect(next!.chapterIndex, 2);
      expect(prev.pages, isNotEmpty);
      expect(next.displayParagraphs, contains('ch-3 第一段。'));
      expect(book.peekNeighbor(-1), isNotNull);
      expect(book.peekNeighbor(1), isNotNull);
      expect(book.pageCacheLength, 2);

      // 首章向前 / 末章向后无邻居，不同步请求。
      book.setCurrentChapter(chapters[0], content: _content('ch-1'));
      expect(book.hasNeighbor(-1), isFalse);
      expect(await book.requestNeighbor(-1), isNull);
      expect(book.peekNeighbor(-1), isNull);

      book.setCurrentChapter(chapters[2], content: _content('ch-3'));
      expect(book.hasNeighbor(1), isFalse);
      expect(await book.requestNeighbor(1), isNull);
    });

    test('未就绪时 requestNeighbor 触发加载并返回预分页数据', () async {
      final chapters = [_chapter('ch-1'), _chapter('ch-2')];
      final requested = <String>[];
      final book = ReaderPagedBook(
        chapters: chapters,
        loadChapterRaw: (chapter) async {
          requested.add(chapter.url);
          return _content(chapter.url);
        },
      );
      addTearDown(book.dispose);
      book.setCurrentChapter(chapters[0], content: _content('ch-1'));
      book.updateLayout(layout);
      expect(book.peekNeighbor(1), isNull);

      final data = await book.requestNeighbor(1);
      expect(data, isNotNull);
      expect(data!.chapterUrl, 'ch-2');
      expect(data.content, _content('ch-2'));
      expect(requested, ['ch-2']);
      expect(book.peekNeighbor(1), isNotNull);
    });

    test('排版参数/尺寸变化使页缓存与预分页失效，背景变化不失效', () async {
      final chapters = [_chapter('ch-1'), _chapter('ch-2')];
      final book = ReaderPagedBook(
        chapters: chapters,
        loadChapterRaw: (chapter) async => _content(chapter.url),
      );
      addTearDown(book.dispose);
      book.setCurrentChapter(chapters[0], content: _content('ch-1'));
      book.updateLayout(layout);
      await book.prefetchAdjacent();
      expect(book.preparedCount, 1);
      expect(book.pageCacheLength, 1);

      // 背景变化不改变 layoutKey → 不失效
      expect(
        book.updateLayout(ReaderPagedLayoutSpec(
          settings: settings.copyWith(background: ReaderBackground.night),
          contentSize: box,
          textScaler: TextScaler.noScaling,
        )),
        isFalse,
      );
      expect(book.preparedCount, 1);

      // 字号变化 → 整体失效
      expect(
        book.updateLayout(ReaderPagedLayoutSpec(
          settings: settings.copyWith(fontSize: 12),
          contentSize: box,
          textScaler: TextScaler.noScaling,
        )),
        isTrue,
      );
      expect(book.preparedCount, 0);
      expect(book.pageCacheLength, 0);
      expect(book.peekNeighbor(1), isNull);

      await book.prefetchAdjacent();
      expect(book.preparedCount, 1);
      // 内容尺寸变化 → 失效
      expect(
        book.updateLayout(ReaderPagedLayoutSpec(
          settings: settings.copyWith(fontSize: 12),
          contentSize: const Size(320, 240),
          textScaler: TextScaler.noScaling,
        )),
        isTrue,
      );
      expect(book.preparedCount, 0);
      expect(book.pageCacheLength, 0);
    });

    test('正文内容变化使该章预分页失效并按新内容重排', () async {
      final chapters = [_chapter('ch-1'), _chapter('ch-2')];
      int loadCalls = 0;
      final book = ReaderPagedBook(
        chapters: chapters,
        loadChapterRaw: (chapter) async {
          loadCalls++;
          return _content(chapter.url);
        },
      );
      addTearDown(book.dispose);
      book.setCurrentChapter(chapters[0], content: _content('ch-1'));
      book.updateLayout(layout);
      await book.prefetchAdjacent();
      expect(book.peekNeighbor(1), isNotNull);
      expect(loadCalls, 1);

      const updated = '更新后的第二章正文。\n\n这是新的第二段内容。';
      book.updateContent('ch-2', updated);
      expect(book.peekNeighbor(1), isNull);
      expect(book.pageCacheLength, 0);

      final data = await book.requestNeighbor(1);
      expect(data, isNotNull);
      expect(data!.content, updated);
      expect(data.displayParagraphs, contains('更新后的第二章正文。'));
      // 正文已更新 → 不再走 loader
      expect(loadCalls, 1);
    });

    test('内容 revision 失效会清正文并在途任务，强制重新加载', () async {
      final chapters = [_chapter('ch-1'), _chapter('ch-2')];
      final pending = Completer<String>();
      var loadCalls = 0;
      final book = ReaderPagedBook(
        chapters: chapters,
        loadChapterRaw: (chapter) {
          loadCalls++;
          if (loadCalls == 1) return pending.future;
          return Future<String>.value(_content('最新'));
        },
      );
      addTearDown(book.dispose);
      book.setCurrentChapter(chapters[0], content: _content('ch-1'));
      book.updateLayout(layout);
      final oldPrefetch = book.prefetchAdjacent();

      book.invalidateContent('ch-2');
      pending.complete('陈旧第二章正文');
      await oldPrefetch;
      expect(book.peekNeighbor(1), isNull);

      final fresh = await book.requestNeighbor(1);
      expect(fresh!.content, _content('最新'));
      expect(loadCalls, 2);
    });

    test('预取失败不抛出，边界请求可重试并在成功后恢复', () async {
      final chapters = [_chapter('ch-1'), _chapter('ch-2')];
      int calls = 0;
      final book = ReaderPagedBook(
        chapters: chapters,
        loadChapterRaw: (chapter) async {
          calls++;
          if (calls == 1) throw StateError('预取失败');
          return _content(chapter.url);
        },
      );
      addTearDown(book.dispose);
      book.setCurrentChapter(chapters[0], content: _content('ch-1'));
      book.updateLayout(layout);

      await book.prefetchAdjacent();
      expect(calls, 1);
      expect(book.peekNeighbor(1), isNull);

      final data = await book.requestNeighbor(1);
      expect(data, isNotNull);
      expect(calls, 2);
    });
  });

  group('世代保护与取消', () {
    test('快速切章后旧任务完成不得写回当前窗口', () async {
      final chapters = [
        _chapter('ch-1', index: 0),
        _chapter('ch-2', index: 1),
        _chapter('ch-3', index: 2),
      ];
      final completers = <String, Completer<String>>{
        'ch-2': Completer<String>(),
        'ch-1': Completer<String>(),
        'ch-3': Completer<String>(),
      };
      final book = ReaderPagedBook(
        chapters: chapters,
        loadChapterRaw: (chapter) => completers[chapter.url]!.future,
      );
      addTearDown(book.dispose);

      book.setCurrentChapter(chapters[0], content: _content('ch-1'));
      book.updateLayout(layout);
      final genAtStart = book.generation;
      final prefetch = book.prefetchAdjacent();
      // 预取 ch-2 在途
      expect(book.peekNeighbor(1), isNull);

      // 快速切到 ch-2：世代前进，旧任务应被丢弃
      book.setCurrentChapter(chapters[1], content: '当前第二章正文。');
      expect(book.generation, greaterThan(genAtStart));

      completers['ch-2']!.complete('陈旧的第二章抓取结果。');
      await prefetch;

      // 切回上一章后请求下一章，验证陈旧任务没有覆盖当前第二章正文。
      book.setCurrentChapter(chapters[0], content: _content('ch-1'));
      final currentSecond = await book.requestNeighbor(1);
      expect(currentSecond!.content, '当前第二章正文。');
      book.setCurrentChapter(chapters[1], content: '当前第二章正文。');

      // 新窗口预取恢复正常
      unawaited(book.prefetchAdjacent());
      completers['ch-1']!.complete(_content('ch-1'));
      completers['ch-3']!.complete(_content('ch-3'));
      await Future<void>.delayed(Duration.zero);
      expect(book.peekNeighbor(-1)!.content, _content('ch-1'));
      expect(book.peekNeighbor(1)!.content, _content('ch-3'));
    });

    test('dispose 后在途任务结果丢弃且不写缓存', () async {
      final chapters = [_chapter('ch-1'), _chapter('ch-2')];
      final completer = Completer<String>();
      final book = ReaderPagedBook(
        chapters: chapters,
        loadChapterRaw: (chapter) => completer.future,
      );
      book.setCurrentChapter(chapters[0], content: _content('ch-1'));
      book.updateLayout(layout);
      final prefetch = book.prefetchAdjacent();
      book.dispose();
      completer.complete(_content('ch-2'));
      await prefetch;
      expect(book.peekNeighbor(1), isNull);
      expect(book.isDisposed, isTrue);
    });
  });
}
