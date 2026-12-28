import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/providers/chapter_list_providers.dart';
import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/models/chapter.dart';
import 'package:novel_app/models/novel.dart';
import 'package:novel_app/widgets/book_page/book_page_hero.dart';
import 'package:novel_app/widgets/book_page/book_page_overflow_menu.dart';
import 'package:novel_app/widgets/book_page/book_page_shell_parts.dart';

Widget _wrap(Widget child) {
  return MaterialApp(
    theme: ThemeData(
      extensions: const <ThemeExtension<dynamic>>[AppColors.light],
    ),
    home: Scaffold(body: child),
  );
}

void main() {
  testWidgets('BookPageHero 展示封面/进度并触发继续阅读与 AI 创作回调', (tester) async {
    final novel = Novel(
      title: '测试小说',
      author: '测试作者',
      url: 'https://example.com/book',
    );
    final state = ChapterListState(
      isLoading: false,
      chapters: [
        Chapter(title: '第一章', url: 'c1', isCached: true),
        Chapter(title: '第二章', url: 'c2'),
      ],
      lastReadChapterIndex: 0,
    );
    var continueCount = 0;
    var aiCount = 0;

    await tester.pumpWidget(
      _wrap(
        BookPageHero(
          novel: novel,
          state: state,
          onContinueReading: () => continueCount++,
          onOpenAiCreate: () => aiCount++,
        ),
      ),
    );

    expect(find.text('测试小说'), findsOneWidget);
    expect(find.text('测试作者'), findsOneWidget);
    expect(find.text('站点'), findsOneWidget);
    expect(find.text('2 章 · 读到 第 1 章'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('已缓存 1 / 2 章'), findsOneWidget);
    expect(find.text('继续阅读 · 第 1 章'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('继续阅读 · 第 1 章'));
    await tester.tap(find.text('AI 创作'));
    expect(continueCount, 1);
    expect(aiCount, 1);
  });

  testWidgets('BookPageOverflowMenu 自定义作品隐藏刷新章节并回传菜单动作', (tester) async {
    final actions = <String>[];
    await tester.pumpWidget(
      _wrap(
        BookPageOverflowMenu(
          isInBookshelf: false,
          isCustomNovel: true,
          onToggleBookshelf: () => actions.add('toggle'),
          onClearCache: () => actions.add('clear'),
          onRefresh: () => actions.add('refresh'),
          onEditTitle: () => actions.add('edit'),
          onSetCover: () => actions.add('cover'),
        ),
      ),
    );

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('加入书架'), findsOneWidget);
    expect(find.text('刷新章节'), findsNothing);
    expect(find.text('清除缓存'), findsOneWidget);
    expect(find.text('设置封面'), findsOneWidget);

    await tester.tap(find.text('编辑书名'));
    await tester.pumpAndSettle();
    expect(actions, ['edit']);
  });

  testWidgets('BookPageErrorView 展示错误文案并触发重试', (tester) async {
    var retryCount = 0;
    await tester.pumpWidget(
      _wrap(
        BookPageErrorView(
          errorMessage: '加载失败',
          onRetry: () => retryCount++,
        ),
      ),
    );

    expect(find.text('加载失败'), findsOneWidget);
    await tester.tap(find.text('重试'));
    expect(retryCount, 1);
  });
}
