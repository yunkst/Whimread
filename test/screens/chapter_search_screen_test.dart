import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/providers/chapter_search_providers.dart';
import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/models/chapter.dart';
import 'package:novel_app/models/novel.dart';
import 'package:novel_app/models/search_result.dart';
import 'package:novel_app/screens/chapter_search_screen.dart';
import 'package:novel_app/screens/reader_screen.dart';
import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/widgets/highlighted_text.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _novelUrl = 'https://example.com/novel/1';
const _chapterUrl = 'https://example.com/novel/1/chapter/1';

final _novel = Novel(title: '测试小说', author: '作者', url: _novelUrl);
final _chapter = Chapter(
  title: '第一章 关键词',
  url: _chapterUrl,
  chapterIndex: 0,
  isCached: true,
);

ChapterSearchResult _result({
  String content = '关键词上下文',
  List<MatchPosition> positions = const [
    MatchPosition(start: 0, end: 3, matchedText: '关键词'),
  ],
  bool titleMatched = false,
  int contentOffsetBase = 0,
}) {
  return ChapterSearchResult(
    novelUrl: _novelUrl,
    novelTitle: _novel.title,
    novelAuthor: _novel.author,
    chapterUrl: _chapterUrl,
    chapterTitle: _chapter.title,
    chapterIndex: 0,
    content: content,
    searchKeywords: const ['关键词'],
    matchPositions: positions,
    cachedAt: DateTime(2026, 1, 2, 3, 4, 5),
    titleMatched: titleMatched,
    contentOffsetBase: contentOffsetBase,
  );
}

Future<ProviderContainer> _pumpScreen(
  WidgetTester tester, {
  Future<ChapterSearchResultSet> Function()? search,
  Future<ChapterSearchResultSet> Function(String query)? searchByQuery,
  Future<List<Chapter>> Function()? chapters,
  NavigatorObserver? observer,
}) async {
  tester.view.physicalSize = const Size(400, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        chaptersListProvider.overrideWith(
            (ref) => chapters?.call() ?? Future.value([_chapter])),
        searchResultsProvider.overrideWith((ref) {
          final query = ref.watch(searchQueryProvider);
          return searchByQuery?.call(query) ??
              search?.call() ??
              Future.value(
                  (results: const <ChapterSearchResult>[], truncated: false));
        }),
      ],
      child: MaterialApp(
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFFB8843A),
            brightness: Brightness.light,
          ),
          extensions: const <ThemeExtension<dynamic>>[AppColors.light],
        ),
        navigatorObservers: [if (observer != null) observer],
        home: ChapterSearchScreen(novel: _novel),
      ),
    ),
  );
  await _settle(tester);
  return ProviderScope.containerOf(
      tester.element(find.byType(ChapterSearchScreen)));
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _submit(WidgetTester tester, String keyword) async {
  await tester.enterText(find.byType(TextField), keyword);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pump();
}

void _searchTest(String description, Future<void> Function(WidgetTester) body) {
  testWidgets(description, (tester) async {
    try {
      await body(tester);
    } finally {
      // 页面日志会安排 1 秒延迟持久化；在 widget invariant 校验前取消。
      LoggerService.resetForTesting();
    }
  });
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LoggerService.resetForTesting();
  });
  tearDown(LoggerService.resetForTesting);

  _searchTest('初始态展示搜索提示且不显示结果', (tester) async {
    final container = await _pumpScreen(tester);

    expect(find.text('搜索章节内容'), findsOneWidget);
    expect(find.text('输入关键词搜索章节内容'), findsOneWidget);
    expect(find.text('仅搜索已缓存（读过）的章节'), findsOneWidget);
    expect(find.byType(Card), findsNothing);
    expect(container.read(searchStateProvider).hasSearched, isFalse);
    expect(container.read(searchStateProvider).isLoading, isFalse);
  });

  _searchTest('纯空白关键词清空搜索状态', (tester) async {
    final container = await _pumpScreen(
      tester,
      search: () async => (results: [_result()], truncated: false),
    );
    await _submit(tester, '关键词');
    await _settle(tester);
    expect(container.read(searchStateProvider).isLoading, isFalse);
    expect(find.byType(Card), findsOneWidget);

    await _submit(tester, '   ');
    await _settle(tester);

    expect(container.read(searchQueryProvider), isEmpty);
    expect(container.read(searchStateProvider).hasSearched, isFalse);
    expect(container.read(searchStateProvider).isLoading, isFalse);
    expect(find.text('输入关键词搜索章节内容'), findsOneWidget);
    expect(find.byTooltip('清除搜索'), findsNothing);
  });

  _searchTest('搜索期间展示 loading，完成后展示结果', (tester) async {
    final completer = Completer<ChapterSearchResultSet>();
    final container = await _pumpScreen(tester, search: () => completer.future);

    await _submit(tester, '关键词');
    await tester.pump();
    expect(find.text('正在搜索...'), findsOneWidget);
    expect(container.read(searchStateProvider).isLoading, isTrue);

    completer.complete((results: [_result()], truncated: false));
    await _settle(tester);
    expect(find.text('正在搜索...'), findsNothing);
    expect(find.byType(Card), findsOneWidget);
    expect(container.read(searchStateProvider).isLoading, isFalse);
  });

  _searchTest('新搜索的 loading 不会被旧结果携带的 previous value 清除', (tester) async {
    final second = Completer<ChapterSearchResultSet>();
    final container = await _pumpScreen(
      tester,
      searchByQuery: (query) => query.contains('第二个')
          ? second.future
          : Future.value((results: [_result()], truncated: false)),
    );

    await _submit(tester, '第一个关键词');
    await _settle(tester);
    expect(find.byType(Card), findsOneWidget);

    await _submit(tester, '第二个关键词');
    await tester.pump();
    expect(container.read(searchStateProvider).isLoading, isTrue);
    expect(find.text('正在搜索...'), findsOneWidget);

    second.complete((results: const <ChapterSearchResult>[], truncated: false));
    await _settle(tester);
    expect(container.read(searchStateProvider).isLoading, isFalse);
  });

  _searchTest('无命中展示明确空态', (tester) async {
    await _pumpScreen(tester);
    await _submit(tester, '不存在');
    await _settle(tester);

    expect(find.text('未找到相关内容'), findsOneWidget);
    expect(find.text('尝试使用其他关键词'), findsOneWidget);
    expect(find.text('提示：可搜索章节标题或内容（仅已缓存章节）'), findsOneWidget);
  });

  _searchTest('仅标题命中不渲染正文高亮', (tester) async {
    await _pumpScreen(
      tester,
      search: () async => (
        results: [
          _result(content: '', positions: const [], titleMatched: true)
        ],
        truncated: false,
      ),
    );
    await _submit(tester, '关键词');
    await _settle(tester);

    expect(find.byType(TitleHighlight), findsOneWidget);
    expect(find.text(' (标题匹配)'), findsOneWidget);
    expect(find.text(' (1处匹配)'), findsNothing);
    expect(_highlightedTexts(tester), ['关键词']);
  });

  _searchTest('正文命中展示上下文、省略号与关键词高亮', (tester) async {
    final content = '${'前文' * 20}关键词${'后文' * 20}';
    await _pumpScreen(
      tester,
      search: () async => (
        results: [
          _result(
            content: content,
            positions: const [
              MatchPosition(start: 40, end: 43, matchedText: '关键词')
            ],
          ),
        ],
        truncated: false,
      ),
    );
    await _submit(tester, '关键词');
    await _settle(tester);

    expect(find.text(' (1处匹配)'), findsOneWidget);
    expect(_highlightedTexts(tester), ['关键词', '关键词']);
    final richText = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((e) => e.text.toPlainText())
        .join('\n');
    expect(richText, contains('...'));
    expect(richText, contains('前文'));
    expect(richText, contains('后文'));
  });

  _searchTest('截断结果提示只显示前 N 章', (tester) async {
    await _pumpScreen(
      tester,
      search: () async => (
        results: [_result(), _result()],
        truncated: true,
      ),
    );
    await _submit(tester, '关键词');
    await _settle(tester);

    expect(find.textContaining('仅显示前 2 章'), findsOneWidget);
  });

  _searchTest('点击结果把完整锚点信息传给阅读器', (tester) async {
    final observer = _RouteSpy();
    final result = _result(
      content: '关键词上下文',
      positions: const [MatchPosition(start: 3, end: 6, matchedText: '关键词')],
      contentOffsetBase: 40,
    );
    await _pumpScreen(
      tester,
      search: () async => (results: [result], truncated: false),
      observer: observer,
    );
    await _submit(tester, '关键词');
    await _settle(tester);

    await tester.tap(find.byType(Card));
    final route = observer.pushed.last as MaterialPageRoute<dynamic>;
    final reader = route.builder(observer.navigator!.context) as ReaderScreen;

    expect(reader.novel.url, _novelUrl);
    expect(reader.chapter.url, _chapterUrl);
    expect(reader.chapters.single.url, _chapterUrl);
    expect(reader.searchResult, same(result));
    expect(reader.searchResult!.firstMatchAbsoluteOffset, 43);
  });

  _searchTest('章节列表失败展示错误原因', (tester) async {
    await _pumpScreen(
      tester,
      search: () async => (results: [_result()], truncated: false),
      chapters: () async => throw StateError('chapter db broken'),
    );
    await _submit(tester, '关键词');
    await _settle(tester);

    expect(find.text('加载章节列表失败'), findsOneWidget);
    expect(find.textContaining('chapter db broken'), findsOneWidget);
  });
}

List<String> _highlightedTexts(WidgetTester tester) {
  final texts = <String>[];
  for (final richText in tester.widgetList<RichText>(find.byType(RichText))) {
    void visit(InlineSpan span) {
      if (span is TextSpan) {
        if (span.style?.backgroundColor != null && span.text != null) {
          texts.add(span.text!);
        }
        for (final child in span.children ?? const <InlineSpan>[]) {
          visit(child);
        }
      }
    }

    visit(richText.text);
  }
  return texts;
}

class _RouteSpy extends NavigatorObserver {
  final pushed = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route);
  }
}
