/// 回归：目录串书——「添加小说」按过期地址落库
///
/// 现象：SPA 站点（前端路由 pushState）从小说 A 页跳到小说 B 页不触发
/// onLoadStart/onLoadStop，`webviewCurrentUrlProvider` 停在 A。点「添加小说」：
///   - 脚本在 B 的 DOM 上跑 → 预览显示 B 的目录（正常）
///   - 却按 A 的 URL 查书架 → 命中 A 已在书架 → B 的章节写进 A 的目录
/// 打开 A → 目录里交错混着 B 的章节。
///
/// 修复：添加小说的页面地址以 WebView 当前文档为准（location.href →
/// getUrl() → 跟踪状态兜底），`{{URL}}` 替换、书架查重、章节落库、跳转
/// 全部用同一个真实地址；提取期间页面跳转则丢弃结果。
///
/// 运行（仓库根目录）：
///   flutter test test/bug/webview_add_novel_fab_stale_url_test.dart
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:novel_app/core/providers/character_providers.dart';
import 'package:novel_app/core/providers/chapter_list_providers.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/core/providers/reader_mark_signal_providers.dart';
import 'package:novel_app/core/providers/side_story_providers.dart';
import 'package:novel_app/core/providers/text_game_providers.dart';
import 'package:novel_app/core/providers/webview_providers.dart';
import 'package:novel_app/core/providers/webview_add_novel_providers.dart';
import 'package:novel_app/models/character.dart';
import 'package:novel_app/models/chapter.dart';
import 'package:novel_app/models/novel.dart';
import 'package:novel_app/models/site_script.dart';
import 'package:novel_app/core/interfaces/repositories/i_novel_repository.dart';
import 'package:novel_app/repositories/novel_repository.dart';
import 'package:novel_app/repositories/chapter_repository.dart';
import 'package:novel_app/repositories/site_script_repository.dart';
import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/services/novel_agent/scenarios/webview_js_executor.dart';
import 'package:novel_app/widgets/webview_add_novel_button.dart';

const _staleTracked = 'https://a.com/book/111';
const _livePage = 'https://a.com/book/222';

const _chapterListJs = '''
(function() {
  const PAGE_URL = '{{URL}}';
  return JSON.stringify({
    title: '小说B',
    chapters: [{title: 'B第一章', url: PAGE_URL + '1.html'}]
  });
})()
''';

/// 假 Platform 控制器：地址探测 + 目录脚本求值
class _FakePlatformController extends PlatformInAppWebViewController {
  _FakePlatformController({
    this.pageHref = _livePage,
    this.nativeUrl = 'about:blank',
    this.navigateAfterExtraction,
  }) : super.implementation(
            const PlatformInAppWebViewControllerCreationParams(id: 'fake'));

  /// 页面自身 location.href
  String pageHref;

  /// 原生 getUrl() 的返回
  final String nativeUrl;

  /// 目录脚本跑完后页面跳到此地址（模拟提取期间用户/站点跳转）
  String? navigateAfterExtraction;

  /// 收到的目录脚本函数体（断言 {{URL}} 已替换成真实地址）
  final extractionBodies = <String>[];

  @override
  Future<CallAsyncJavaScriptResult?> callAsyncJavaScript({
    required String functionBody,
    Map<String, dynamic> arguments = const <String, dynamic>{},
    ContentWorld? contentWorld,
  }) async {
    if (functionBody.trim() == WebViewJsExecutor.pageUrlProbeJs) {
      return CallAsyncJavaScriptResult(value: pageHref);
    }
    extractionBodies.add(functionBody);
    if (navigateAfterExtraction != null) {
      pageHref = navigateAfterExtraction!;
    }
    return CallAsyncJavaScriptResult(
      value: jsonEncode({
        'title': '小说B',
        'chapters': [
          {'title': 'B第一章', 'url': '$_livePage/1.html'},
          {'title': 'B第二章', 'url': '$_livePage/2.html'},
        ],
      }),
    );
  }

  @override
  Future<WebUri?> getUrl() async => WebUri(nativeUrl);
}

class _FakeNovelRepo extends Fake implements INovelRepository {
  _FakeNovelRepo(this.stored);

  /// 页面地址 → 书架中已存原始 URL
  final Map<String, String> stored;
  final queried = <String>[];

  @override
  Future<String?> findExistingBookshelfUrl(String novelUrl) async {
    queried.add(novelUrl);
    return stored[novelUrl];
  }
}

class _FakeBookshelfWriter extends Fake implements IBookshelfWriter {
  final added = <Novel>[];

  @override
  Future<int> addToBookshelf(Novel novel) async {
    added.add(novel);
    return 1;
  }
}

class _FakeChapterWriter extends Fake implements IChapterWriter {
  ({String novelUrl, List<Chapter> chapters})? cached;

  @override
  Future<void> cacheNovelChapters(
      String novelUrl, List<Chapter> chapters) async {
    cached = (novelUrl: novelUrl, chapters: chapters);
  }
}

class _MockSiteScriptRepo extends Mock implements SiteScriptRepository {}

// ---- 作品页依赖钉死（跳转目标页不触真实 DB），与
//      chapter_list_deactivate_ref_disposed_test 相同 ----

class _FakeChapterList extends ChapterListByUrl {
  @override
  ChapterListState build(String novelUrl) =>
      const ChapterListState(isLoading: false, chapters: []);
}

class _StaticGamesNotifier extends TextGamesNotifier {
  _StaticGamesNotifier(super.ref);

  // 不加 @override：仅绕过真实 DB 初始化
  TextGamesState build() => const TextGamesState();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  SiteScript buildScript() => SiteScript(
        id: 's1',
        domain: 'a.com',
        urlPattern: '',
        chapterListJs: _chapterListJs,
        chapterContentJs: '',
        sampleUrl: '',
        createdAt: 0,
        lastUsedAt: 0,
        useCount: 0,
        verified: 1,
      );

  Future<
      ({
        ProviderContainer container,
        _FakeNovelRepo novelRepo,
        _FakeBookshelfWriter bookshelfWriter,
        _FakeChapterWriter chapterWriter,
        _FakePlatformController platform,
      })> pumpFab(
    WidgetTester tester, {
    required Map<String, String> stored,
    _FakePlatformController? platform,
  }) async {
    final novelRepo = _FakeNovelRepo(stored);
    final bookshelfWriter = _FakeBookshelfWriter();
    final chapterWriter = _FakeChapterWriter();
    final ctrl = platform ?? _FakePlatformController();
    final scriptRepo = _MockSiteScriptRepo();
    final container = ProviderContainer(
      overrides: [
        webviewCurrentSiteScriptProvider
            .overrideWith((ref) async => buildScript()),
        novelRepositoryProvider.overrideWithValue(novelRepo),
        bookshelfWriterProvider.overrideWithValue(bookshelfWriter),
        chapterWriterProvider.overrideWithValue(chapterWriter),
        siteScriptRepositoryProvider.overrideWithValue(scriptRepo),
        chapterListByUrlProvider.overrideWith(() => _FakeChapterList()),
        preloadProgressByUrlProvider(_staleTracked)
            .overrideWith((ref) => const Stream.empty()),
        preloadProgressByUrlProvider(_livePage)
            .overrideWith((ref) => const Stream.empty()),
        sideStoryCountsProvider(_staleTracked)
            .overrideWith((ref) async => const <String, int>{}),
        sideStoryCountsProvider(_livePage)
            .overrideWith((ref) async => const <String, int>{}),
        readerMarkCountByChapterProvider(_staleTracked)
            .overrideWith((ref) async => const <String, int>{}),
        readerMarkCountByChapterProvider(_livePage)
            .overrideWith((ref) async => const <String, int>{}),
        characterListProvider(_staleTracked)
            .overrideWith((ref) async => const <Character>[]),
        characterListProvider(_livePage)
            .overrideWith((ref) async => const <Character>[]),
        textGamesProvider.overrideWith((ref) => _StaticGamesNotifier(ref)),
      ],
    );
    addTearDown(container.dispose);

    container.read(webviewCurrentUrlProvider.notifier).state = _staleTracked;
    container.read(webviewControllerProvider.notifier).setController(
          InAppWebViewController.fromPlatform(platform: ctrl),
        );

    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: WebViewAddNovelFab()),
        ),
      ),
    );
    await tester.pump();

    return (
      container: container,
      novelRepo: novelRepo,
      bookshelfWriter: bookshelfWriter,
      chapterWriter: chapterWriter,
      platform: ctrl,
    );
  }

  setUp(() {
    LoggerService.resetForTesting();
    addTearDown(LoggerService.resetForTesting);
    // Fluttertoast 平台通道：mock 掉避免 toast 抛 MissingPluginException
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('PonnamKarthik/fluttertoast'),
      (call) async => null,
    );
  });

  testWidgets('页面已跳到小说 B、地址栏状态仍是 A：章节按 B 落库，不写进 A', (tester) async {
    final h = await pumpFab(
      tester,
      stored: {
        // A 早已在书架——旧实现会用 A 命中「已在书架」分支
        _staleTracked: _staleTracked,
        // B 也在书架，已存 URL 是尾部斜杠变体
        _livePage: '$_livePage/',
      },
    );

    await tester.tap(find.byTooltip('添加小说'));
    await tester.pumpAndSettle();

    expect(h.novelRepo.queried, [_livePage],
        reason: '书架查重必须用页面真实地址，而不是过期的事件跟踪状态');
    expect(h.chapterWriter.cached?.novelUrl, '$_livePage/');
    expect(
      h.chapterWriter.cached?.chapters.map((c) => c.url),
      ['$_livePage/1.html', '$_livePage/2.html'],
    );
    expect(h.bookshelfWriter.added, isEmpty, reason: 'B 已在书架，不应重复插入');

    // 跟踪状态被纠正为真实地址
    expect(h.container.read(webviewCurrentUrlProvider), _livePage);
    // {{URL}} 替换用的也是真实地址
    expect(h.platform.extractionBodies.single, contains('"$_livePage"'));
    expect(h.platform.extractionBodies.single, isNot(contains('{{URL}}')));

    // 跳转到的作品页会排一个日志持久化 Timer；取消它而不是推进假时钟掩盖
    LoggerService.resetForTesting();
  });

  testWidgets('B 不在书架：新增书架行与章节都用真实地址', (tester) async {
    final h = await pumpFab(
      tester,
      stored: {_staleTracked: _staleTracked},
    );

    await tester.tap(find.byTooltip('添加小说'));
    // 预览弹窗打开期间 FAB 仍显示转圈动画，pumpAndSettle 永不收敛，按帧推进
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // 预览弹窗出现 → 确认添加
    expect(find.text('预览小说信息'), findsOneWidget);
    expect(find.text(_livePage), findsOneWidget, reason: '预览展示真实来源地址');
    await tester.tap(find.text('添加到书架'));
    await tester.pumpAndSettle();

    expect(h.novelRepo.queried, [_livePage]);
    expect(h.bookshelfWriter.added.single.url, _livePage);
    expect(h.chapterWriter.cached?.novelUrl, _livePage);

    LoggerService.resetForTesting();
  });

  testWidgets('提取期间页面跳走：丢弃结果，不落库不跳转', (tester) async {
    final platform = _FakePlatformController(
      navigateAfterExtraction: 'https://a.com/book/333',
    );
    final h = await pumpFab(
      tester,
      stored: {_staleTracked: _staleTracked, _livePage: '$_livePage/'},
      platform: platform,
    );

    await tester.tap(find.byTooltip('添加小说'));
    await tester.pumpAndSettle();

    expect(h.chapterWriter.cached, isNull, reason: '结果不属于跳转后的页面，不能落库');
    expect(h.bookshelfWriter.added, isEmpty);
    expect(find.byTooltip('添加小说'), findsOneWidget, reason: '不应跳转到作品页');
  });

  testWidgets('页面与原生都给不出真实地址：退到跟踪状态，原流程可用', (tester) async {
    final h = await pumpFab(
      tester,
      stored: {_staleTracked: _staleTracked},
      platform: _FakePlatformController(
        pageHref: 'about:blank',
        nativeUrl: 'about:blank',
      ),
    );

    await tester.tap(find.byTooltip('添加小说'));
    await tester.pumpAndSettle();

    expect(h.novelRepo.queried, [_staleTracked]);
    expect(h.chapterWriter.cached?.novelUrl, _staleTracked);

    LoggerService.resetForTesting();
  });
}
