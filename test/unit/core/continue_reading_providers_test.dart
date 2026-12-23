/// 续读卡 provider 回归测试
///
/// 回归背景（2026-12-23 3.4.0-preview.1）：`continueReadingInfo` 曾在
/// `await getLastReadTimes()` 之后才 `ref.watch(bookshelfNovelsProvider)`。
/// Riverpod 重算会清空旧依赖订阅；等待期间 autoDispose 的
/// `bookshelfNovelsProvider` 失去监听被销毁，随后重建成 loading → 返回 null，
/// 其完成又触发本 provider 重算，形成无限重启循环，书架续读卡在 120dp
/// 占位与 8dp 空态之间交替，整页上下抖动。本测试断言 provider 只装配一次。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/controllers/chapter_list/chapter_loader.dart';
import 'package:novel_app/core/interfaces/repositories/i_chapter_repository.dart';
import 'package:novel_app/core/interfaces/repositories/i_novel_repository.dart';
import 'package:novel_app/core/providers/continue_reading_providers.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/core/providers/service_providers.dart';
import 'package:novel_app/models/chapter.dart';
import 'package:novel_app/models/novel.dart';
import 'package:novel_app/models/reading_anchor.dart';

/// 计数用桩仓储：记录 getLastReadTimes 调用次数以捕获重算循环。
///
/// 故意在 getLastReadTimes 中让出事件循环，模拟真实 SQLite 查询的异步窗口
/// （原缺陷只在依赖 provider 于 await 期间被 autoDispose 时才触发）。
class _CountingNovelRepository implements INovelRepository {
  int lastReadTimesCalls = 0;

  @override
  Future<Map<String, int>> getLastReadTimes() async {
    lastReadTimesCalls++;
    await Future<void>.delayed(const Duration(milliseconds: 10));
    // 主线书与（更新更近的）番外行同时在表里：续读卡必须选主线书。
    return {
      'https://example.com/main': 100,
      'https://example.com/side': 999,
    };
  }

  @override
  Future<List<Novel>> getNovels() async => [
        Novel(
          title: '主线书',
          author: '作者',
          url: 'https://example.com/main',
        ),
      ];

  @override
  Future<int> getLastReadChapter(String novelUrl) async => 1;

  @override
  Future<ReadingAnchor?> getLastReadAnchor(String novelUrl) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('未实现的仓储方法: ${invocation.memberName}');
}

class _FakeChapterLoader implements ChapterLoader {
  @override
  Future<List<Chapter>> loadChapters(String novelUrl,
          {bool forceRefresh = false}) async =>
      [
        Chapter(title: '第 1 章', url: 'https://example.com/main/1'),
        Chapter(
          title: '第 2 章',
          url: 'https://example.com/main/2',
          chapterIndex: 1,
        ),
      ];

  @override
  Future<List<Chapter>> refreshFromBackend(String novelUrl,
          {bool forceRefresh = false}) async =>
      const [];

  @override
  Future<int> loadLastReadChapter(String novelUrl) async => -1;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('未实现的加载器方法: ${invocation.memberName}');
}

class _FakeChapterRepository implements IChapterRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('本测试不应访问章节仓储: ${invocation.memberName}');
}

void main() {
  test('continueReadingInfo 只装配一次（无重构循环）且选主线书而非番外', () async {
    final repo = _CountingNovelRepository();
    final container = ProviderContainer(
      overrides: [
        novelRepositoryProvider.overrideWithValue(repo),
        chapterLoaderProvider.overrideWithValue(_FakeChapterLoader()),
        chapterRepositoryProvider.overrideWithValue(_FakeChapterRepository()),
      ],
    );
    addTearDown(container.dispose);

    // 挂一个监听者保持 autoDispose provider 存活（等价于 BookshelfScreen watch）
    final sub = container.listen(continueReadingInfoProvider, (_, __) {});
    addTearDown(sub.close);

    final info = await container.read(continueReadingInfoProvider.future);

    expect(info, isNotNull);
    expect(info!.novel.url, 'https://example.com/main');
    expect(info.novel.title, '主线书');
    expect(info.chapterIndex, 1);
    expect(info.totalChapters, 2);

    // 让事件循环/微任务跑一段时间：原缺陷在此窗口内会连续重算数十次。
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(
      repo.lastReadTimesCalls,
      1,
      reason: '续读卡 provider 不得循环重建（否则书架整页抖动）',
    );
  });
}
