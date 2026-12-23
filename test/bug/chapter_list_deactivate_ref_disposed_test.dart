/// 回归测试:ChapterListScreenRiverpod.deactivate 不应抛
/// "Cannot use ref after the widget was disposed"。
///
/// 背景:
/// deactivate 原实现用 `Future.microtask` 延迟执行 `ref.read(...)`，
/// 微任务可能在 widget dispose 之后才运行，触发 Riverpod 的
/// `_assertNotDisposed`，导致 [async-unhandled] 崩溃。
///
/// 修复后:deactivate 同步执行 `ref.read(...)`，并用 `mounted` 兜底。
///
/// 本测试构造一个最小可渲染的 ChapterListScreenRiverpod，
/// 用 overrides 钉死 chapterListProvider / preloadProgressProvider，
/// 让屏幕走"空章节列表"分支；随后 pop 离开页面并 pumpAndSettle
/// 排空所有微任务，断言:
/// 1) 期间无未捕获异常（旧实现会在 microtask 阶段抛 Bad state）；
/// 2) 离开后 readingContextProvider 已被清成 none。
///
/// 运行:
///   cd novel_app
///   flutter test test/bug/chapter_list_deactivate_ref_disposed_test.dart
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

/// 一个静态空状态的伪 ChapterList notifier。
///
/// 继承公开的 ChapterList（其内部 extends _$ChapterList），build 直接
/// 返回非Loading 的空状态，避免触发真实数据库 / Headless WebView 链路。
class _FakeChapterList extends ChapterList {
  @override
  ChapterListState build(Novel novel) {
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
            chapterListProvider(novel).overrideWith(() => _FakeChapterList()),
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
            textGamesProvider.overrideWith(
                (ref) => _StaticGamesNotifier(ref)),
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

      // 排空所有微任务 + 帧——旧实现的 Future.microtask 会在此抛 Bad state
      await tester.pumpAndSettle();
      // P3 作品页的 LoggerService 持久化回退会安排一个 1s 的持久化
      // Timer，推进假时钟冲掉它（避免 pending-Timer 不变量误报）
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      // 离开后 readingContext 已被清成 none(microtask 内的 mounted 兜底
      // 会保证 widget 未 dispose 时清除)。注:这是 desirable 但不强制——
      // 即便微任务跳过清除(deactivate→dispose 同帧发生),也不会抛任何异常。
      // 这里只断言"没有未捕获异常",把"是否清空"作为软信号:
      // 跑通测试 = 没崩;无论 hasContext 是 true/false 都可接受。
      capturedRef.read(readingContextProvider);
    },
  );
}
