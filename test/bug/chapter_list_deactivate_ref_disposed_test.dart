/// 回归测试:ChapterListScreenRiverpod.deactivate 不应抛
/// "Cannot use ref after the widget was disposed"。
///
/// 背景:
/// deactivate 原实现用 `Future.microtask` 延迟执行 `ref.read(...)`，
/// 微任务可能在 widget dispose 之后才运行，触发 Riverpod 的
/// `_assertNotDisposed`，导致 [async-unhandled] 崩溃。
///
/// 修复后:deactivate 通过 build 期捕获的根 ProviderContainer 安排微任务清理，
/// 即使 State 已 dispose 也不会再访问失效的 ref。
///
/// 本测试构造一个最小可渲染的 BookPageScreen，用 overrides 钉死
/// chapterListProvider 等依赖，让屏幕走"空章节列表"分支；随后 pop 离开页面并
/// 排空微任务，确定性断言:
/// 1) 期间无未捕获异常；
/// 2) readingContextProvider 已被清成 none。
///
/// 运行（在仓库根目录）:
///   flutter test --no-pub test/bug/chapter_list_deactivate_ref_disposed_test.dart
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:novel_app/core/providers/chapter_list_providers.dart';
import 'package:novel_app/core/providers/character_providers.dart';
import 'package:novel_app/core/providers/reader_mark_signal_providers.dart';
import 'package:novel_app/models/character.dart';
import 'package:novel_app/core/providers/reading_context_providers.dart';
import 'package:novel_app/core/providers/text_game_providers.dart';
import 'package:novel_app/core/providers/side_story_providers.dart';
import 'package:novel_app/models/novel.dart';
import 'package:novel_app/screens/book_page_screen.dart';
import 'package:novel_app/services/logger_service.dart';

/// 一个静态空状态的伪 ChapterList notifier。
///
/// 继承稳定 URL family 的 ChapterListByUrl，build 直接返回非 Loading 的
/// 空状态，避免触发真实数据库 / Headless WebView 链路。
class _FakeChapterList extends ChapterListByUrl {
  @override
  ChapterListState build(String novelUrl) {
    return const ChapterListState(
      isLoading: false,
      chapters: [],
    );
  }
}

/// 空状态的伪文字游戏 notifier（绕过 TextGamesNotifier 的真实 DB 初始化）
class _StaticGamesNotifier extends TextGamesNotifier {
  _StaticGamesNotifier(super.ref);

  // build 不加 @override：父类经 _$TextGamesNotifier mixin 提供签名的
  // 具体实现，子类重写仅为返回静态空状态（绕过真实 DB 初始化）
  TextGamesState build() => const TextGamesState();
}

void main() {
  testWidgets(
    'deactivate 后排空微任务不抛 "Cannot use ref after disposed"，且清空 readingContext',
    (tester) async {
      LoggerService.resetForTesting();
      addTearDown(LoggerService.resetForTesting);
      final novel = Novel(
        title: '测试小说',
        author: '佚名',
        url: 'https://example.com/novel/test',
      );

      late WidgetRef capturedRef;
      final child = Consumer(
        builder: (context, ref, _) {
          capturedRef = ref;
          return MaterialApp(
            home: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute(
                builder: (_) => BookPageScreen(novel: novel),
              ),
            ),
          );
        },
      );

      // P3 作品页布局较大，放大测试面避免与本次回归无关的 RenderFlex 溢出
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            chapterListByUrlProvider.overrideWith(() => _FakeChapterList()),
            preloadProgressByUrlProvider(novel.url)
                .overrideWith((ref) => const Stream.empty()),
            // v58 起章节列表页 build 会 watch sideStoryCountsProvider（番外
            // 徽标）——必须钉死：真实实现走 DB，在 testWidgets 的 fake_async
            // 区等不到 ffi isolate 的真实事件（pumpAndSettle 卡死）；报错
            // 路径又会经 LoggerService 安排持久化 Timer，留下 pending Timer。
            sideStoryCountsProvider(novel.url)
                .overrideWith((ref) async => const <String, int>{}),
            // P3 作品页新增 watch 的三个 provider 同样钉死，避免真实 DB
            // 读取在 fake_async 区留下 pending Timer
            readerMarkCountByChapterProvider(novel.url)
                .overrideWith((ref) async => const <String, int>{}),
            characterListProvider(novel.url)
                .overrideWith((ref) async => const <Character>[]),
            textGamesProvider.overrideWith((ref) => _StaticGamesNotifier(ref)),
          ],
          child: child,
        ),
      );
      // 等首帧 + PostFrame 回调（initState 设 readingContext）跑完
      await tester.pumpAndSettle();

      // 进入页面后 readingContext 应已设置
      expect(
        capturedRef.read(readingContextProvider).novelUrl,
        novel.url,
        reason: 'initState 应设置 readingContext.novelUrl',
      );

      // 触发 deactivate：pop 离开页面
      final navigator =
          tester.state<NavigatorState>(find.byType(Navigator).first);
      navigator.pop();

      // 排空所有微任务 + 帧——旧实现的 Future.microtask 会在此抛 Bad state。
      await tester.pumpAndSettle();
      // 取消日志持久化回退 Timer，而不是推进固定 2 秒假时钟掩盖 pending Timer。
      LoggerService.resetForTesting();

      // 离开后必须确定性清空上下文，而不是把 true/false 都当作通过。
      final contextAfterPop = capturedRef.read(readingContextProvider);
      expect(contextAfterPop.hasContext, isFalse);
      expect(contextAfterPop.novelTitle, isNull);
      expect(contextAfterPop.novelUrl, isNull);
      expect(contextAfterPop.chapterTitle, isNull);
      expect(contextAfterPop.chapterUrl, isNull);
      expect(contextAfterPop.quote, isNull);
    },
  );
}
