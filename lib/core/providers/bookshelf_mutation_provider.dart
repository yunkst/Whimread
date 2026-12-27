/// BookshelfMutationNotifier —— 书架写路径的统一收口。
///
/// 所有改 `bookshelf` 表的写操作必须经此 Notifier。
/// Notifier 内部统一执行"写库 → invalidate(bookshelfNovelsProvider)"，
/// 调用方再也无需手记"写完 invalidate"，从根本上消除浏览器添加小说后书架不刷新
/// 这一类架构缺陷。
///
/// 关键约定：
/// - **不持状态**（`build()` 返回 void）——这是写操作聚合，不是状态机
/// - **`_wrap` 统一收口**——所有写方法都走它；失败不 invalidate（避免半真半假 UI）
/// - **`toggleBookshelf` 双分支也走 `_wrap`**——避免任何路径绕开 invalidate
/// - **`removeCoverMediaId` 是 `updateCoverMediaIdByUrl(_, null)` 的 convenience**
///
/// 新设计：书架按"小说来源"派生（全部/原创/联网），用户不可调整。
/// 因此本 Notifier 不再暴露 moveToBookshelf / copyToBookshelf / addNovelToBookshelf
/// ——分类由 URL 决定，无法手动改；addNovel/removeNovel/toggleBookshelf 仍保留，
/// 因为加/移除整本小说到书架页仍是有意义的写操作。
library;

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:sqflite/sqflite.dart';

import '../../models/novel.dart';
import '../../models/text_game.dart';
import '../../repositories/novel_repository.dart';
import '../../services/novel_agent/agent_scenario.dart' show ScenarioIds;
import 'bookshelf_providers.dart';
import 'continue_reading_providers.dart';
import 'database_providers.dart';
import 'scenario_sessions_provider.dart';
import 'side_story_signal_provider.dart';
import 'text_game_providers.dart';

part 'bookshelf_mutation_provider.g.dart';

/// 书架写操作聚合 Notifier（无状态）。
///
/// 8 个公共方法：addNovel / removeNovel / toggleBookshelf /
/// updateTitle / updateCoverMediaId / removeCoverMediaId /
/// backfillCoverUrl / updateReadProgress / createNovel。
@riverpod
class BookshelfMutation extends _$BookshelfMutation {
  @override
  void build() {
    // 无状态——只做写聚合。build() 仅返回 void，避免引入额外生命周期。
  }

  /// 把小说加入书架。
  ///
  /// 透传 [IBookshelfWriter.addToBookshelf] 返回的插入行 id，
  /// Agent 工具（如 create_novel）需要这个 id 作为响应字段。
  Future<int> addNovel(Novel novel) =>
      _wrap(() => _writer.addToBookshelf(novel));

  /// 把小说从书架移除。
  Future<void> removeNovel(String novelUrl) =>
      _wrap(() => _writer.removeFromBookshelf(novelUrl));

  /// 查找绑定到该小说的文字游戏（供移出书架确认文案/级联删除共用）。
  ///
  /// 书架列表的 Novel 经 `Novel.fromMap` 已带 id；若入口传入的 Novel 缺 id
  /// （如某些临时构造），按 URL 回查一次。
  Future<List<TextGame>> boundGames(Novel novel) async {
    final repo = ref.read(novelRepositoryProvider);
    final storedUrl =
        await repo.findExistingBookshelfUrl(novel.url) ?? novel.url;
    final int? novelId = novel.id ?? (await repo.getNovelByUrl(storedUrl))?.id;
    if (novelId == null) return const <TextGame>[];
    final all = await ref.read(textGameRepositoryProvider).listAll();
    return all
        .where((g) => g.sourceNovelId != null && g.sourceNovelId == novelId)
        .toList(growable: false);
  }

  /// 移出书架（完整级联，唯一写路径）。
  ///
  /// 书架页与作品页共用：取消正在进行的绑定文字游戏会话 → 在同一事务内
  /// 删除绑定文字游戏、番外树与小说行。取消会话是进程内副作用，无法随
  /// SQLite 回滚；因此所有可能失败的绑定查询都会在取消前完成，数据库写入
  /// 则全部由单个事务保证“全成或全撤”。事务失败时书架/游戏/番外均保持
  /// 原样，调用方可提示用户重试。
  /// 网页添加/Agent 工具等仅需移除小说行的路径仍可用 [removeNovel]。
  Future<void> removeNovelCascade(Novel novel) async {
    final repo = ref.read(novelRepositoryProvider);
    final storedUrl =
        await repo.findExistingBookshelfUrl(novel.url) ?? novel.url;

    // fail-closed：确认弹窗和这里共用同一查询。查询失败必须上抛，绝不能
    // 在“不知道是否有绑定游戏”的情况下继续删除。
    final games = await boundGames(novel);
    if (games.isNotEmpty) {
      final session = ref
          .read(scenarioSessionsProvider.notifier)
          .getIfExists(ScenarioIds.textGame);
      if (session != null &&
          games.any((g) => g.chatSessionId == session.sessionId)) {
        await session.cancel();
      }
    }

    final db = await ref.read(databaseConnectionProvider).database;
    await db.transaction((txn) async {
      final novelRows = await txn.query(
        'bookshelf',
        columns: ['id'],
        where: 'url = ? AND isSideStory = 0',
        whereArgs: [storedUrl],
        limit: 1,
      );
      if (novelRows.isEmpty) {
        throw StateError('小说已不在书架中，请刷新后重试');
      }
      final novelId = novelRows.single['id'] as int;

      // 事务内重新读取绑定关系，避免确认后到写库前发生并发变更。
      final boundRows = await txn.query(
        'text_games',
        columns: ['id', 'chatSessionId'],
        where: 'sourceNovelId = ?',
        whereArgs: [novelId],
      );
      final expectedGames = {
        for (final game in games)
          if (game.id != null) (id: game.id!, sessionId: game.chatSessionId),
      };
      for (final row in boundRows) {
        final identity = (
          id: row['id'] as int,
          sessionId: row['chatSessionId'] as int,
        );
        if (!expectedGames.contains(identity)) {
          throw StateError('文字游戏绑定关系已变化，请重试');
        }
      }

      for (final row in boundRows) {
        final sessionId = row['chatSessionId'] as int;
        await txn.delete(
          'chat_sessions',
          where: 'id = ?',
          whereArgs: [sessionId],
        );
        await txn.delete(
          'text_games',
          where: 'id = ?',
          whereArgs: [row['id']],
        );
      }

      await _deleteSideStoryForest(txn, storedUrl);

      final removed = await txn.delete(
        'bookshelf',
        where: 'url = ? AND isSideStory = 0',
        whereArgs: [storedUrl],
      );
      if (removed == 0) {
        throw StateError('小说移除失败，请重试');
      }
    });

    // 只有事务提交成功后才通知 UI，避免失败路径刷新出半真半假的数据。
    if (games.isNotEmpty) ref.invalidate(textGamesProvider);
    ref.read(sideStorySignalProvider(storedUrl).notifier).bump();
    _invalidateBookshelf();
  }

  /// 在同一个事务内删除宿主下的整片番外森林（含任意层级子番外）。
  ///
  /// 与 SideStoryRepository.deleteSideStoryTree 的清理范围保持一致，但使用
  /// 调用方的事务，避免“游戏已删、番外删一半、小说移除失败”的不可补偿状态。
  Future<void> _deleteSideStoryForest(
    DatabaseExecutor txn,
    String anchorNovelUrl,
  ) async {
    final initialChildren = await txn.query(
      'bookshelf',
      columns: ['url'],
      where: 'isSideStory = 1 AND anchorNovelUrl = ?',
      whereArgs: [anchorNovelUrl],
    );
    final pending = <String>[
      for (final child in initialChildren) child['url'] as String,
    ];
    final visited = <String>{anchorNovelUrl};
    while (pending.isNotEmpty) {
      final sideStoryUrl = pending.removeLast();
      if (!visited.add(sideStoryUrl)) continue;
      final children = await txn.query(
        'bookshelf',
        columns: ['url'],
        where: 'isSideStory = 1 AND anchorNovelUrl = ?',
        whereArgs: [sideStoryUrl],
      );
      for (final child in children) {
        final url = child['url'] as String;
        if (!visited.contains(url)) pending.add(url);
      }

      final chapterRows = await txn.query(
        'novel_chapters',
        columns: ['chapterUrl'],
        where: 'novelUrl = ?',
        whereArgs: [sideStoryUrl],
      );
      for (final chapter in chapterRows) {
        final chapterUrl = chapter['chapterUrl'] as String;
        await txn.delete(
          'paragraph_annotations',
          where: 'chapterUrl = ?',
          whereArgs: [chapterUrl],
        );
        await txn.delete(
          'chapter_versions',
          where: 'chapterUrl = ?',
          whereArgs: [chapterUrl],
        );
      }
      await txn.delete(
        'chapter_cache',
        where: 'novelUrl = ?',
        whereArgs: [sideStoryUrl],
      );
      await txn.delete(
        'reader_marks',
        where: 'novelUrl = ?',
        whereArgs: [sideStoryUrl],
      );
      await txn.delete(
        'reader_bookmarks',
        where: 'novelUrl = ?',
        whereArgs: [sideStoryUrl],
      );
      await txn.delete(
        'bookshelf',
        where: 'url = ? AND isSideStory = 1',
        whereArgs: [sideStoryUrl],
      );
      await txn.delete(
        'novel_chapters',
        where: 'novelUrl = ?',
        whereArgs: [sideStoryUrl],
      );
    }
  }

  /// 切换小说的书架归属（在则移除 / 不在则加入）。
  ///
  /// 先按归一化 URL 定位已存行：命中 → 按已存原始 URL 移除（`WHERE url=?`
  /// 是精确匹配，传入机械变体 URL 会删 0 行且 UI 误以为已移除）；
  /// 未命中 → 加入。两分支都经 [_wrap]，因此 invalidate 一定触发。
  Future<void> toggleBookshelf(Novel novel) async {
    final writer = _writer;
    final storedUrl =
        await ref.read(novelRepositoryProvider).findExistingBookshelfUrl(
              novel.url,
            );
    if (storedUrl != null) {
      await _wrap(() => writer.removeFromBookshelf(storedUrl));
    } else {
      await _wrap(() => writer.addToBookshelf(novel));
    }
  }

  /// 更新小说标题。
  Future<void> updateTitle(String novelUrl, String newTitle) =>
      _wrap(() => _writer.updateTitle(novelUrl, newTitle));

  /// 更新小说封面媒体 ID（图/视频）。
  Future<void> updateCoverMediaId(String novelUrl, String? mediaId) =>
      _wrap(() => _writer.updateCoverMediaIdByUrl(novelUrl, mediaId));

  /// 清空小说封面媒体 ID（回到程序化占位）。
  Future<void> removeCoverMediaId(String novelUrl) =>
      _wrap(() => _writer.updateCoverMediaIdByUrl(novelUrl, null));

  /// 回填小说封面图 URL（chapter_list_js 抓取的 cover_url）。
  ///
  /// coverUrl 为 null/空 → 直接跳过（保留原值），不写库不 invalidate。
  /// 用于「添加小说」FAB 对已在书架的小说静默补封面。
  Future<void> backfillCoverUrl(String novelUrl, String? coverUrl) async {
    final cleaned = coverUrl?.trim();
    if (cleaned == null || cleaned.isEmpty) return;
    await _wrap(() => _writer.updateCoverUrlByUrl(novelUrl, cleaned));
  }

  /// 更新阅读进度（最近阅读章节索引）。
  ///
  /// 内部走 `_writer.updateLastReadChapter`，与其他写方法一样经 [_wrap]：
  /// 成功 → invalidate `bookshelfNovelsProvider`，书架页"最近阅读"立即刷新；
  /// 失败 → 异常上抛，**不** invalidate（避免半真半假 UI）。
  ///
  /// 这是修复"阅读完返回书架看不到进度更新"bug 的核心收口点：之前
  /// [ReaderContentController] 直接调 `INovelRepository.updateLastReadChapter`
  /// 绕过 Notifier，写库成功但书架列表 Provider 无从得知，导致 UI 不刷新。
  Future<void> updateReadProgress(String novelUrl, int chapterIndex) =>
      _wrap(() => _writer.updateLastReadChapter(novelUrl, chapterIndex));

  /// 创建新小说（不依赖浏览器 URL，由 Agent 工具或独立入口调用）。
  ///
  /// 透传 [IBookshelfWriter.createNovel] 的返回值（已落库的 Novel）。
  Future<Novel> createNovel({
    required String title,
    required String author,
    String? description,
    String? coverUrl,
    String? backgroundSetting,
  }) =>
      _wrap<Novel>(() => _writer.createNovel(
            title: title,
            author: author,
            description: description,
            coverUrl: coverUrl,
            backgroundSetting: backgroundSetting,
          ));

  // ===== 内部 =====

  IBookshelfWriter get _writer => ref.read(bookshelfWriterProvider);

  /// 统一收口：写库 + invalidate(bookshelfNovelsProvider)。
  ///
  /// 同时 invalidate `onlineNovelsProvider`——站点 Tab 列表
  /// （`bookshelfShelvesProvider`）依赖它级联刷新。
  ///
  /// 书架数据真身是按书架分桶的 `shelfNovelsProvider` / `shelfCacheStatsProvider`
  /// （family · keepAlive，卡片式滑动切换依赖相邻书架暖数据），故一并 invalidate
  /// 整个 family；`bookshelfNovelsProvider` 仅是委托层，保留 invalidate 以维持
  /// 既有"写完书架必刷"的注释契约。
  ///
  /// **失败不 invalidate**：若 [op] 抛异常，异常向上抛，`ref.invalidate`
  /// 不执行——避免 UI 显示"写了但没刷干净"的半真半假状态。
  Future<T> _wrap<T>(Future<T> Function() op) async {
    final result = await op();
    _invalidateBookshelf();
    return result;
  }

  void _invalidateBookshelf() {
    ref.invalidate(bookshelfNovelsProvider);
    ref.invalidate(shelfNovelsProvider);
    ref.invalidate(shelfCacheStatsProvider);
    ref.invalidate(onlineNovelsProvider);
    // 阅读进度/书架变更后，「最近阅读」排序与续读卡也要刷新
    // （此前缺这两个失效，读完返回书架排序滞后）。
    ref.invalidate(shelfLastReadTimesProvider);
    ref.invalidate(continueReadingInfoProvider);
  }
}
