/// BookshelfMutationNotifier 单元测试
///
/// 收口所有书架表写路径的 Notifier 测试：
/// - 9 个公共方法（addNovel / removeNovel / toggleBookshelf /
///   updateTitle / updateCoverMediaId / removeCoverMediaId /
///   backfillCoverUrl / updateReadProgress / createNovel）
/// - 每次成功 → 对应 writer 方法被调一次 + `shelfNovelsProvider(_allShelf)` 被 invalidate
/// - writer 抛异常 → 异常向上抛 + **不** invalidate（避免半真半假 UI）
/// - toggleBookshelf 双分支：已存在（findExistingBookshelfUrl 命中）→ 按已存
///   URL remove / 未命中 → add
///
/// 新设计：不再有 moveToBookshelf / copyToBookshelf ——书架分类由 URL 派生，
/// 不存在"把小说从 A 书架搬到 B 书架"的概念。
///
/// 运行:
///   cd novel_app
///   flutter test test/unit/core/providers/bookshelf_mutation_provider_test.dart
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import 'package:novel_app/core/providers/bookshelf_mutation_provider.dart';
import 'package:novel_app/core/providers/bookshelf_providers.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/core/interfaces/repositories/i_novel_repository.dart';
import 'package:novel_app/models/bookshelf.dart';
import 'package:novel_app/models/novel.dart';
import 'package:novel_app/repositories/novel_repository.dart';
import 'package:novel_app/repositories/text_game_repository.dart';
import 'package:novel_app/models/text_game.dart';

import 'bookshelf_mutation_provider_test.mocks.dart';

const _allShelf = Bookshelf(kind: BookshelfKind.all, name: '全部');

/// `IBookshelfWriter` 是 Repository 文件内部定义的 abstract interface，
/// Mockito `mockBuilder` 无法索引到。手写最小 fake 用 verify 计数最直接。
class _FakeBookshelfWriter implements IBookshelfWriter {
  int addToBookshelfCalls = 0;
  int removeFromBookshelfCalls = 0;
  int updateTitleCalls = 0;
  int updateCoverMediaIdByUrlCalls = 0;
  int updateCoverUrlByUrlCalls = 0;
  int updateLastReadChapterCalls = 0;
  int createNovelCalls = 0;
  int nextInsertId = 1;

  Novel? lastAddedNovel;
  String? lastRemovedUrl;
  ({String url, String title})? lastTitleUpdate;
  ({String url, String? mediaId})? lastCoverUpdate;
  ({String url, String? coverUrl})? lastCoverUrlUpdate;
  ({String url, int chapterIndex})? lastProgressUpdate;
  Novel? createdNovel;

  // 可选:让测试塞入一次性的抛异常
  Object? throwOnce;
  Object? progressThrowOnce;

  @override
  Future<void> removeNovelCascade(
    String storedUrl,
    List<({int id, int sessionId})> expectedGames,
  ) async {}

  @override
  Future<int> addToBookshelf(Novel novel) async {
    if (throwOnce != null) {
      final e = throwOnce!;
      throwOnce = null;
      throw e;
    }
    addToBookshelfCalls++;
    lastAddedNovel = novel;
    return nextInsertId++;
  }

  @override
  Future<int> removeFromBookshelf(String novelUrl) async {
    if (throwOnce != null) {
      final e = throwOnce!;
      throwOnce = null;
      throw e;
    }
    removeFromBookshelfCalls++;
    lastRemovedUrl = novelUrl;
    return 1;
  }

  @override
  Future<int> updateTitle(String novelUrl, String newTitle) async {
    if (throwOnce != null) {
      final e = throwOnce!;
      throwOnce = null;
      throw e;
    }
    updateTitleCalls++;
    lastTitleUpdate = (url: novelUrl, title: newTitle);
    return 1;
  }

  @override
  Future<int> updateCoverMediaIdByUrl(String novelUrl, String? mediaId) async {
    if (throwOnce != null) {
      final e = throwOnce!;
      throwOnce = null;
      throw e;
    }
    updateCoverMediaIdByUrlCalls++;
    lastCoverUpdate = (url: novelUrl, mediaId: mediaId);
    return 1;
  }

  @override
  Future<int> updateCoverUrlByUrl(String novelUrl, String? coverUrl) async {
    if (throwOnce != null) {
      final e = throwOnce!;
      throwOnce = null;
      throw e;
    }
    updateCoverUrlByUrlCalls++;
    lastCoverUrlUpdate = (url: novelUrl, coverUrl: coverUrl);
    return 1;
  }

  @override
  Future<int> updateLastReadChapter(String novelUrl, int chapterIndex) async {
    if (progressThrowOnce != null) {
      final e = progressThrowOnce!;
      progressThrowOnce = null;
      throw e;
    }
    updateLastReadChapterCalls++;
    lastProgressUpdate = (url: novelUrl, chapterIndex: chapterIndex);
    return 1;
  }

  @override
  Future<Novel> createNovel({
    required String title,
    required String author,
    String? description,
    String? coverUrl,
    String? backgroundSetting,
  }) async {
    if (throwOnce != null) {
      final e = throwOnce!;
      throwOnce = null;
      throw e;
    }
    createNovelCalls++;
    createdNovel = createdNovel ??
        Novel(
          title: title,
          author: author,
          url: 'created_url',
          description: description,
          coverUrl: coverUrl,
          backgroundSetting: backgroundSetting,
        );
    return createdNovel!;
  }
}

@GenerateMocks([INovelRepository, TextGameRepository])
void main() {
  late _FakeBookshelfWriter fakeWriter;
  late MockINovelRepository mockNovelRepo;
  late MockTextGameRepository mockGameRepo;
  late ProviderContainer container;

  // 跟踪 shelfNovelsProvider(_allShelf) 被重新求值的次数（invalidate 验证）。
  int novelsReloadCount = 0;

  setUp(() {
    fakeWriter = _FakeBookshelfWriter();
    mockNovelRepo = MockINovelRepository();
    mockGameRepo = MockTextGameRepository();

    // 默认 stubs
    when(mockNovelRepo.isInBookshelf(any)).thenAnswer((_) async => false);
    when(mockGameRepo.listAll()).thenAnswer((_) async => const <TextGame>[]);

    container = ProviderContainer(
      overrides: [
        bookshelfWriterProvider.overrideWithValue(fakeWriter),
        novelRepositoryProvider.overrideWithValue(mockNovelRepo),
        textGameRepositoryProvider.overrideWithValue(mockGameRepo),
        // 旁路掉真正的 DB 加载：用计数器 Provider 替换，并保持订阅以观察
        // invalidate 是否触发重新求值。
        shelfNovelsProvider(_allShelf).overrideWith((ref) async {
          novelsReloadCount++;
          return <Novel>[];
        }),
      ],
    );

    // 保持 shelfNovelsProvider(_allShelf) 长期订阅，确保 invalidate 触发 rebuild。
    // fireImmediately: true 触发首次求值（novelsReloadCount → 1）。
    container.listen(
      shelfNovelsProvider(_allShelf),
      (_, __) {},
      fireImmediately: true,
    );
  });

  tearDown(() {
    container.dispose();
  });

  Novel makeNovel({String url = 'https://example.com/n1'}) => Novel(
        title: '测试小说',
        author: '作者甲',
        url: url,
      );

  // ============================================================
  // addNovel
  // ============================================================
  group('addNovel', () {
    test(
        '调 writer.addToBookshelf + 返回插入 id + invalidate shelfNovelsProvider(_allShelf)',
        () async {
      final before = novelsReloadCount;
      fakeWriter.nextInsertId = 42;

      final novel = makeNovel();
      final id = await container
          .read(bookshelfMutationProvider.notifier)
          .addNovel(novel);

      // 强制等待 invalidate 触发的 rebuild 落地
      await container.read(shelfNovelsProvider(_allShelf).future);

      expect(fakeWriter.addToBookshelfCalls, 1);
      expect(fakeWriter.lastAddedNovel, equals(novel));
      expect(id, 42,
          reason: 'addNovel 应把 writer.addToBookshelf 返回的插入 id 透传给调用方');
      expect(novelsReloadCount, greaterThan(before),
          reason: 'addNovel 成功后 shelfNovelsProvider(_allShelf) 应被 invalidate');
    });

    test('writer 抛异常 → 上抛 + 不 invalidate', () async {
      fakeWriter.throwOnce = StateError('db error');

      final before = novelsReloadCount;

      await expectLater(
        container
            .read(bookshelfMutationProvider.notifier)
            .addNovel(makeNovel()),
        throwsA(isA<StateError>()),
      );
      // 给可能的 lazy rebuild 一些时间确认它没发生
      await Future<void>.delayed(Duration.zero);
      expect(novelsReloadCount, equals(before),
          reason: '失败路径必须不 invalidate，避免半真半假 UI');
    });
  });

  // ============================================================
  // removeNovel
  // ============================================================
  group('removeNovel', () {
    test('调 writer.removeFromBookshelf + invalidate', () async {
      final before = novelsReloadCount;

      await container
          .read(bookshelfMutationProvider.notifier)
          .removeNovel('https://example.com/n1');

      await container.read(shelfNovelsProvider(_allShelf).future);

      expect(fakeWriter.removeFromBookshelfCalls, 1);
      expect(fakeWriter.lastRemovedUrl, 'https://example.com/n1');
      expect(novelsReloadCount, greaterThan(before));
    });

    test('writer 抛异常 → 上抛 + 不 invalidate', () async {
      fakeWriter.throwOnce = StateError('db error');

      final before = novelsReloadCount;

      await expectLater(
        container.read(bookshelfMutationProvider.notifier).removeNovel('u'),
        throwsA(isA<StateError>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(novelsReloadCount, equals(before));
    });
  });

  // ============================================================
  // boundGames —— 删除前绑定查询必须完整、失败必须上抛
  // ============================================================
  group('boundGames', () {
    TextGame makeGame({int? id, int? sourceNovelId}) => TextGame(
          id: id,
          title: '游戏',
          sourceNovelId: sourceNovelId,
          settings: const GameSettings(),
          chatSessionId: 100,
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        );

    test('按已存 URL 定位小说并只返回绑定当前小说的游戏', () async {
      const variantUrl = 'https://example.com/n1/';
      const storedUrl = 'https://example.com/n1';
      final bound = makeGame(id: 1, sourceNovelId: 42);
      final other = makeGame(id: 2, sourceNovelId: 43);
      final unbound = makeGame(id: 3);
      when(mockNovelRepo.findExistingBookshelfUrl(variantUrl))
          .thenAnswer((_) async => storedUrl);
      when(mockGameRepo.listAll()).thenAnswer(
        (_) async => [bound, other, unbound],
      );
      final novel = Novel(
        id: 42,
        title: '测试小说',
        author: '作者甲',
        url: variantUrl,
      );

      final result = await container
          .read(bookshelfMutationProvider.notifier)
          .boundGames(novel);

      expect(result, [bound]);
      verify(mockNovelRepo.findExistingBookshelfUrl(variantUrl)).called(1);
      verifyNever(mockNovelRepo.getNovelByUrl(any));
    });

    test('Novel 缺 id 时按已存 URL 回查 id', () async {
      const url = 'https://example.com/n1';
      final bound = makeGame(id: 1, sourceNovelId: 42);
      when(mockNovelRepo.findExistingBookshelfUrl(url))
          .thenAnswer((_) async => url);
      when(mockNovelRepo.getNovelByUrl(url)).thenAnswer(
        (_) async => Novel(id: 42, title: '测试小说', author: '作者甲', url: url),
      );
      when(mockGameRepo.listAll()).thenAnswer((_) async => [bound]);

      final result = await container
          .read(bookshelfMutationProvider.notifier)
          .boundGames(makeNovel(url: url));

      expect(result, [bound]);
      verify(mockNovelRepo.getNovelByUrl(url)).called(1);
    });

    test('游戏列表查询失败 → 上抛，绝不降级为空列表', () async {
      when(mockNovelRepo.findExistingBookshelfUrl(any))
          .thenAnswer((_) async => null);
      when(mockGameRepo.listAll()).thenThrow(StateError('query failed'));
      final novel = Novel(
        id: 42,
        title: '测试小说',
        author: '作者甲',
        url: 'https://example.com/n1',
      );

      await expectLater(
        container.read(bookshelfMutationProvider.notifier).boundGames(novel),
        throwsA(isA<StateError>()),
      );
    });

    test('小说定位查询失败 → 上抛', () async {
      when(mockNovelRepo.findExistingBookshelfUrl(any))
          .thenThrow(StateError('lookup failed'));

      await expectLater(
        container
            .read(bookshelfMutationProvider.notifier)
            .boundGames(makeNovel()),
        throwsA(isA<StateError>()),
      );
      verifyNever(mockGameRepo.listAll());
    });
  });

  // ============================================================
  // toggleBookshelf —— 双分支（按归一化定位的已存 URL 收口）
  // ============================================================
  group('toggleBookshelf', () {
    test('已存在 → 按已存原始 URL removeFromBookshelf + invalidate', () async {
      // 传入变体 URL，命中已存行：移除必须用已存 URL（精确 WHERE）
      when(mockNovelRepo.findExistingBookshelfUrl('https://a.com/1/'))
          .thenAnswer((_) async => 'https://a.com/1');

      final before = novelsReloadCount;

      final novel = makeNovel(url: 'https://a.com/1/');
      await container
          .read(bookshelfMutationProvider.notifier)
          .toggleBookshelf(novel);

      await container.read(shelfNovelsProvider(_allShelf).future);

      verify(mockNovelRepo.findExistingBookshelfUrl('https://a.com/1/'))
          .called(1);
      expect(fakeWriter.removeFromBookshelfCalls, 1);
      expect(fakeWriter.lastRemovedUrl, 'https://a.com/1');
      expect(fakeWriter.addToBookshelfCalls, 0);
      expect(novelsReloadCount, greaterThan(before));
    });

    test('不存在 → addToBookshelf + invalidate', () async {
      when(mockNovelRepo.findExistingBookshelfUrl('u2'))
          .thenAnswer((_) async => null);

      final before = novelsReloadCount;

      final novel = makeNovel(url: 'u2');
      await container
          .read(bookshelfMutationProvider.notifier)
          .toggleBookshelf(novel);

      await container.read(shelfNovelsProvider(_allShelf).future);

      expect(fakeWriter.addToBookshelfCalls, 1);
      expect(fakeWriter.lastAddedNovel, equals(novel));
      expect(fakeWriter.removeFromBookshelfCalls, 0);
      expect(novelsReloadCount, greaterThan(before));
    });

    test('remove 分支 writer 抛异常 → 上抛 + 不 invalidate', () async {
      when(mockNovelRepo.findExistingBookshelfUrl('u1'))
          .thenAnswer((_) async => 'u1');
      fakeWriter.throwOnce = StateError('db error');

      final before = novelsReloadCount;

      await expectLater(
        container.read(bookshelfMutationProvider.notifier).toggleBookshelf(
              makeNovel(url: 'u1'),
            ),
        throwsA(isA<StateError>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(novelsReloadCount, equals(before));
    });
  });

  // ============================================================
  // updateTitle
  // ============================================================
  group('updateTitle', () {
    test('调 writer.updateTitle + invalidate', () async {
      final before = novelsReloadCount;

      await container
          .read(bookshelfMutationProvider.notifier)
          .updateTitle('u1', '新标题');

      await container.read(shelfNovelsProvider(_allShelf).future);

      expect(fakeWriter.updateTitleCalls, 1);
      expect(fakeWriter.lastTitleUpdate?.url, 'u1');
      expect(fakeWriter.lastTitleUpdate?.title, '新标题');
      expect(novelsReloadCount, greaterThan(before));
    });

    test('writer 抛异常 → 上抛 + 不 invalidate', () async {
      fakeWriter.throwOnce = StateError('db error');

      final before = novelsReloadCount;

      await expectLater(
        container
            .read(bookshelfMutationProvider.notifier)
            .updateTitle('u1', 'x'),
        throwsA(isA<StateError>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(novelsReloadCount, equals(before));
    });
  });

  // ============================================================
  // updateCoverMediaId
  // ============================================================
  group('updateCoverMediaId', () {
    test('调 writer.updateCoverMediaIdByUrl(new) + invalidate', () async {
      final before = novelsReloadCount;

      await container
          .read(bookshelfMutationProvider.notifier)
          .updateCoverMediaId('u1', 'media_42');

      await container.read(shelfNovelsProvider(_allShelf).future);

      expect(fakeWriter.updateCoverMediaIdByUrlCalls, 1);
      expect(fakeWriter.lastCoverUpdate?.url, 'u1');
      expect(fakeWriter.lastCoverUpdate?.mediaId, 'media_42');
      expect(novelsReloadCount, greaterThan(before));
    });

    test('writer 抛异常 → 上抛 + 不 invalidate', () async {
      fakeWriter.throwOnce = StateError('db error');

      final before = novelsReloadCount;

      await expectLater(
        container
            .read(bookshelfMutationProvider.notifier)
            .updateCoverMediaId('u1', null),
        throwsA(isA<StateError>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(novelsReloadCount, equals(before));
    });
  });

  // ============================================================
  // removeCoverMediaId —— 走 writer.updateCoverMediaIdByUrl(_, null)
  // ============================================================
  group('removeCoverMediaId', () {
    test('调 writer.updateCoverMediaIdByUrl(_, null) + invalidate', () async {
      final before = novelsReloadCount;

      await container
          .read(bookshelfMutationProvider.notifier)
          .removeCoverMediaId('u1');

      await container.read(shelfNovelsProvider(_allShelf).future);

      expect(fakeWriter.updateCoverMediaIdByUrlCalls, 1);
      expect(fakeWriter.lastCoverUpdate?.url, 'u1');
      expect(fakeWriter.lastCoverUpdate?.mediaId, isNull);
      expect(novelsReloadCount, greaterThan(before));
    });
  });

  // ============================================================
  // backfillCoverUrl —— cover_url 抓取回填（空值 no-op）
  // ============================================================
  group('backfillCoverUrl', () {
    test('非空 coverUrl → 调 writer.updateCoverUrlByUrl + invalidate', () async {
      final before = novelsReloadCount;

      await container
          .read(bookshelfMutationProvider.notifier)
          .backfillCoverUrl('u1', 'https://a.com/cover.jpg');

      await container.read(shelfNovelsProvider(_allShelf).future);

      expect(fakeWriter.updateCoverUrlByUrlCalls, 1);
      expect(fakeWriter.lastCoverUrlUpdate?.url, 'u1');
      expect(
          fakeWriter.lastCoverUrlUpdate?.coverUrl, 'https://a.com/cover.jpg');
      expect(novelsReloadCount, greaterThan(before));
    });

    test('null / 空串 / 纯空白 → no-op（不写库不 invalidate）', () async {
      final before = novelsReloadCount;

      await container
          .read(bookshelfMutationProvider.notifier)
          .backfillCoverUrl('u1', null);
      await container
          .read(bookshelfMutationProvider.notifier)
          .backfillCoverUrl('u1', '');
      await container
          .read(bookshelfMutationProvider.notifier)
          .backfillCoverUrl('u1', '   ');

      await Future<void>.delayed(Duration.zero);

      expect(fakeWriter.updateCoverUrlByUrlCalls, 0);
      expect(novelsReloadCount, equals(before));
    });

    test('writer 抛异常 → 上抛 + 不 invalidate', () async {
      fakeWriter.throwOnce = StateError('db error');

      final before = novelsReloadCount;

      await expectLater(
        container
            .read(bookshelfMutationProvider.notifier)
            .backfillCoverUrl('u1', 'https://a.com/c.jpg'),
        throwsA(isA<StateError>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(novelsReloadCount, equals(before));
    });
  });

  // ============================================================
  // updateReadProgress
  // 修"阅读完返回书架看不到进度更新" bug 的核心收口点。
  // ============================================================
  group('updateReadProgress', () {
    test('调 writer.updateLastReadChapter + invalidate', () async {
      final before = novelsReloadCount;

      await container
          .read(bookshelfMutationProvider.notifier)
          .updateReadProgress('u1', 5);

      await container.read(shelfNovelsProvider(_allShelf).future);

      expect(fakeWriter.updateLastReadChapterCalls, 1);
      expect(fakeWriter.lastProgressUpdate?.url, 'u1');
      expect(fakeWriter.lastProgressUpdate?.chapterIndex, 5);
      expect(novelsReloadCount, greaterThan(before),
          reason: 'updateReadProgress 成功后书架列表应 invalidate,'
              ' 修复"返回书架看不到进度"bug');
    });

    test('writer 抛异常 → 上抛 + 不 invalidate', () async {
      fakeWriter.progressThrowOnce = StateError('db error');

      final before = novelsReloadCount;

      await expectLater(
        container
            .read(bookshelfMutationProvider.notifier)
            .updateReadProgress('u1', 5),
        throwsA(isA<StateError>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(novelsReloadCount, equals(before),
          reason: '失败路径必须不 invalidate，避免半真半假 UI');
    });
  });

  // ============================================================
  // createNovel —— 返回 Novel，需走 _wrap 也能 invalidate
  // ============================================================
  group('createNovel', () {
    test('调 writer.createNovel + 返回 Novel + invalidate', () async {
      final before = novelsReloadCount;

      final result =
          await container.read(bookshelfMutationProvider.notifier).createNovel(
                title: '新建',
                author: '作者',
              );

      await container.read(shelfNovelsProvider(_allShelf).future);

      expect(fakeWriter.createNovelCalls, 1);
      expect(result, isA<Novel>(),
          reason: 'createNovel 应把 writer.createNovel 的结果透传给调用方');
      expect(novelsReloadCount, greaterThan(before));
    });

    test('writer 抛异常 → 上抛 + 不 invalidate', () async {
      fakeWriter.throwOnce = StateError('db error');

      final before = novelsReloadCount;

      await expectLater(
        container.read(bookshelfMutationProvider.notifier).createNovel(
              title: 'x',
              author: 'y',
            ),
        throwsA(isA<StateError>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(novelsReloadCount, equals(before));
    });
  });
}
