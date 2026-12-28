import 'package:sqflite/sqflite.dart';
import '../models/novel.dart';
import '../models/reading_anchor.dart';
import '../services/logger_service.dart';
import '../core/interfaces/repositories/i_novel_repository.dart';
import '../utils/novel_url_normalizer.dart';
import 'base_repository.dart';

/// 书架写操作能力接口（[NovelRepository] 实现，不导出）。
///
/// 仅 [BookshelfMutationNotifier] 通过 `bookshelfWriterProvider` 持有此类型引用。
/// 设计意图：写方法从 [INovelRepository] 移除后，普通调用方拿不到这些方法，
/// 编译期阻止"直接写库忘 invalidate"。
///
/// 注意：`updateLastReadChapter` 同时存在于 [INovelRepository]（仅历史查询/兜底
/// 路径仍可能直接调用，但书架表写操作须经 Notifier）。书架写路径已收敛至
/// [BookshelfMutationNotifier.updateReadProgress]，本接口保留此方法让
/// [BookshelfMutationNotifier.updateReadProgress] 走与其他写方法相同的
/// `_writer` 收口路径。
abstract interface class IBookshelfWriter {
  Future<int> addToBookshelf(Novel novel);
  Future<int> removeFromBookshelf(String novelUrl);
  Future<int> updateTitle(String novelUrl, String newTitle);
  Future<int> updateCoverMediaIdByUrl(String novelUrl, String? mediaId);
  Future<int> updateLastReadChapter(String novelUrl, int chapterIndex);

  /// 根据 URL 更新小说封面图 URL（来自 chapter_list_js 的 cover_url 字段）
  ///
  /// 已存在的小说无封面时由「添加小说」FAB 回填；不影响 coverMediaId。
  /// coverUrl 为 null/空 → 不写入（保留原值）。返回受影响行数。
  Future<int> updateCoverUrlByUrl(String novelUrl, String? coverUrl);
  Future<Novel> createNovel({
    required String title,
    required String author,
    String? description,
    String? coverUrl,
    String? backgroundSetting,
  });

  /// 单事务删除小说、绑定文字游戏/会话与整片番外森林。
  /// [expectedGames] 用于删除前复核绑定关系，确认后发生变化时 fail-closed。
  Future<void> removeNovelCascade(
    String storedUrl,
    List<({int id, int sessionId})> expectedGames,
  );
}

/// 小说数据仓库
///
/// 负责小说元数据和阅读进度的数据库操作
class NovelRepository extends BaseRepository
    implements INovelRepository, IBookshelfWriter {
  /// 构造函数 - 接受数据库连接实例
  NovelRepository({required super.dbConnection});

  /// 添加小说到书架
  ///
  /// 先按归一化 URL 查重（手动添加与书架同步对同一本书常拿到 URL 机械变体，
  /// 逐字比较会让书架出现两行同一本书）；命中则走既有行刷新分支。
  /// URL 已存在时**不删旧插新**（旧 ConflictAlgorithm.replace 会静默清空
  /// lastReadChapter/lastReadTime/coverMediaId，2026-09 审查 P1）：
  /// 只刷新内容元数据；coverUrl/coverMediaId 仅在新值非空时覆盖；
  /// 返回既有行的 id，调用方（Agent create_novel 等）拿到的 id 语义不变。
  @override
  Future<int> addToBookshelf(Novel novel) {
    return guard(
      'novel.addToBookshelf',
      () async {
        final db = await database;
        final existingUrl = await findExistingBookshelfUrl(novel.url);
        if (existingUrl != null) {
          return await _refreshExistingRow(db, existingUrl, novel);
        }
        final inserted = await db.insert(
          'bookshelf',
          {
            'title': novel.title,
            'author': novel.author,
            'url': novel.url,
            'coverUrl': novel.coverUrl,
            'coverMediaId': novel.coverMediaId,
            'description': novel.description,
            'backgroundSetting': novel.backgroundSetting,
            'addedAt': DateTime.now().millisecondsSinceEpoch,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );

        if (inserted != 0) {
          LoggerService.instance.i(
            '添加小说到书架: ${novel.title}',
            category: LogCategory.database,
            tags: ['novel', 'add', 'success'],
          );
          return inserted;
        }

        return await _refreshExistingRow(db, novel.url, novel);
      },
      message: (e) => '添加小说到书架失败: ${novel.title} - $e',
      category: LogCategory.database,
      tags: ['novel', 'add', 'failed'],
    );
  }

  /// 已存在行的元数据刷新（阅读进度字段 lastReadChapter/lastReadTime 不触碰）
  ///
  /// [storedUrl] 书架中已存的原始 URL，更新与回查 id 都以它为键。
  /// coverUrl 仅在新值非空时覆盖（空值保留原值，与 coverMediaId、
  /// updateCoverUrlByUrl 同语义）：书架同步的旧脚本不带封面槽位，
  /// 若无条件覆盖会把既有封面静默抹成 null。
  Future<int> _refreshExistingRow(
      Database db, String storedUrl, Novel novel) async {
    final updateMap = <String, dynamic>{
      'title': novel.title,
      'author': novel.author,
      'description': novel.description,
      'backgroundSetting': novel.backgroundSetting,
    };
    final cover = novel.coverUrl?.trim();
    if (cover != null && cover.isNotEmpty) {
      updateMap['coverUrl'] = cover;
    }
    if (novel.coverMediaId != null) {
      updateMap['coverMediaId'] = novel.coverMediaId;
    }
    await db.update(
      'bookshelf',
      updateMap,
      where: 'url = ?',
      whereArgs: [storedUrl],
    );

    final rows = await db.query(
      'bookshelf',
      columns: ['id'],
      where: 'url = ?',
      whereArgs: [storedUrl],
      limit: 1,
    );
    final existingId = rows.isEmpty ? 0 : (rows.first['id'] as int? ?? 0);

    LoggerService.instance.i(
      '小说已存在,刷新元数据: ${novel.title} (id=$existingId)',
      category: LogCategory.database,
      tags: ['novel', 'add', 'existing_refreshed'],
    );
    return existingId;
  }

  /// 从书架移除小说
  @override
  Future<int> removeFromBookshelf(String novelUrl) {
    return guard(
      'novel.removeFromBookshelf',
      () async {
        final db = await database;
        final result = await db.delete(
          'bookshelf',
          where: 'url = ?',
          whereArgs: [novelUrl],
        );

        LoggerService.instance.i(
          '从书架移除小说: $novelUrl',
          category: LogCategory.database,
          tags: ['novel', 'remove', 'success'],
        );

        return result;
      },
      message: (e) => '从书架移除小说失败: $novelUrl - $e',
      category: LogCategory.database,
      tags: ['novel', 'remove', 'failed'],
    );
  }

  /// 获取所有小说（书架可见的主线小说；番外行 isSideStory=1 不在列）
  @override
  Future<List<Novel>> getNovels() async {
    if (isWebPlatform) {
      return [];
    }

    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'novels',
      where: 'isSideStory = 0',
      orderBy: 'lastReadTime DESC, addedAt DESC',
    );

    return [for (final map in maps) Novel.fromMap(map)];
  }

  /// 检查小说是否在书架中
  ///
  /// 精确匹配走 SQL 快路径；未命中再按归一化 URL 兜底（书架为个人数据，
  /// 行数量级小，Dart 侧扫描可接受）。
  @override
  Future<bool> isInBookshelf(String novelUrl) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'bookshelf',
      where: 'url = ?',
      whereArgs: [novelUrl],
      limit: 1,
    );
    if (maps.isNotEmpty) return true;
    return await findExistingBookshelfUrl(novelUrl) != null;
  }

  /// 查找书架中与 [novelUrl] 归一化后相同的既有行原始 URL
  ///
  /// 手动添加存浏览器当前页 URL，书架同步存页面提取的 href，同一本书
  /// 两者常有机械差异（协议/大小写/尾部斜杠/锚点/默认端口），逐字比较
  /// 会产生重复条目。命中时返回已存原始 URL——后续章节缓存、阅读进度、
  /// 移除操作都必须沿用该键，避免关联数据写散到两个 URL 下。
  @override
  Future<String?> findExistingBookshelfUrl(String novelUrl) async {
    final db = await database;
    final rows = await db.query('bookshelf', columns: ['url']);
    for (final row in rows) {
      final stored = row['url'] as String?;
      if (stored != null &&
          NovelUrlNormalizer.looselyEquals(stored, novelUrl)) {
        return stored;
      }
    }
    return null;
  }

  /// 更新最后阅读章节
  @override
  Future<int> updateLastReadChapter(String novelUrl, int chapterIndex) {
    // 高频操作（每次翻页都触发），失败必须可见
    return guard(
      'novel.updateLastReadChapter',
      () async {
        final db = await database;
        return await db.update(
          'bookshelf',
          {
            'lastReadChapter': chapterIndex,
            'lastReadTime': DateTime.now().millisecondsSinceEpoch,
          },
          where: 'url = ?',
          whereArgs: [novelUrl],
        );
      },
      message: (e) =>
          '更新最后阅读章节失败: novelUrl=$novelUrl chapterIndex=$chapterIndex - $e',
      category: LogCategory.database,
      tags: ['novel', 'last_read', 'failed'],
    );
  }

  /// 获取章内阅读位置锚点
  ///
  /// 刻意不走 guard：失败属可降级场景——记 warning 日志后返回 null，
  /// 不上抛（业务逻辑而非统一错误守护）。
  @override
  Future<ReadingAnchor?> getLastReadAnchor(String novelUrl) async {
    try {
      final db = await database;
      final maps = await db.query(
        'bookshelf',
        columns: ['lastReadAnchor'],
        where: 'url = ?',
        whereArgs: [novelUrl],
        limit: 1,
      );
      if (maps.isEmpty) return null;
      return ReadingAnchor.decode(maps.first['lastReadAnchor'] as String?);
    } catch (e, stackTrace) {
      LoggerService.instance.w(
        '读取章内阅读位置锚点失败: novelUrl=$novelUrl - $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['novel', 'read_anchor', 'failed'],
      );
      return null;
    }
  }

  /// 更新章内阅读位置锚点（仅更新 lastReadAnchor 列，不触碰 lastReadTime）
  ///
  /// 高频写入（滚动节流），失败只记日志不上抛——锚点丢失只影响
  /// 恢复精度，不应打断阅读流程。刻意不走 BookshelfMutationNotifier
  /// 收口，理由见 [INovelRepository.updateLastReadAnchor] 注释。
  @override
  Future<int> updateLastReadAnchor(
      String novelUrl, ReadingAnchor anchor) async {
    try {
      final db = await database;
      return await db.update(
        'bookshelf',
        {'lastReadAnchor': anchor.encode()},
        where: 'url = ?',
        whereArgs: [novelUrl],
      );
    } catch (e, stackTrace) {
      LoggerService.instance.w(
        '更新章内阅读位置锚点失败: novelUrl=$novelUrl - $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['novel', 'read_anchor', 'failed'],
      );
      return 0;
    }
  }

  /// 更新小说书名
  @override
  Future<int> updateTitle(String novelUrl, String newTitle) async {
    if (isWebPlatform) {
      return 0;
    }

    return guard(
      'novel.updateTitle',
      () async {
        final db = await database;
        final result = await db.update(
          'bookshelf',
          {'title': newTitle},
          where: 'url = ?',
          whereArgs: [novelUrl],
        );

        LoggerService.instance.i(
          '更新小说书名: $novelUrl -> $newTitle',
          category: LogCategory.database,
          tags: ['novel', 'update_title', 'success'],
        );

        return result;
      },
      message: (e) => '更新小说书名失败: $novelUrl - $e',
      category: LogCategory.database,
      tags: ['novel', 'update_title', 'failed'],
    );
  }

  /// 更新小说背景设定
  @override
  Future<int> updateBackgroundSetting(
      String novelUrl, String? backgroundSetting) async {
    if (isWebPlatform) {
      return 0;
    }

    return guard(
      'novel.updateBackgroundSetting',
      () async {
        final db = await database;
        return await db.update(
          'bookshelf',
          {'backgroundSetting': backgroundSetting},
          where: 'url = ?',
          whereArgs: [novelUrl],
        );
      },
      message: (e) => '更新背景设定失败: novelUrl=$novelUrl - $e',
      category: LogCategory.database,
      tags: ['novel', 'background', 'failed'],
    );
  }

  /// 获取小说背景设定
  @override
  Future<String?> getBackgroundSetting(String novelUrl) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'bookshelf',
      columns: ['backgroundSetting'],
      where: 'url = ?',
      whereArgs: [novelUrl],
    );

    if (maps.isNotEmpty) {
      return maps.first['backgroundSetting'] as String?;
    }
    return null;
  }

  /// 获取上次阅读的章节索引。
  ///
  /// 约定：无阅读记录（不在书架或该列为空）返回 -1，0 是合法的章节索引（第一章），
  /// 调用方用 `< 0` 判定无记录，不要把 -1 当作章节索引直接使用。
  @override
  Future<int> getLastReadChapter(String novelUrl) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'bookshelf',
      columns: ['lastReadChapter'],
      where: 'url = ?',
      whereArgs: [novelUrl],
    );

    if (maps.isNotEmpty) {
      return maps.first['lastReadChapter'] as int? ?? -1;
    }
    return -1;
  }

  @override
  Future<Map<String, int>> getLastReadTimes() async {
    final db = await database;
    final maps = await db.query(
      'bookshelf',
      columns: ['url', 'lastReadTime'],
      where: 'lastReadTime IS NOT NULL',
    );
    return {
      for (final m in maps)
        if (m['url'] != null && m['lastReadTime'] != null)
          m['url'] as String: m['lastReadTime'] as int,
    };
  }

  /// 根据 URL 查找小说（用于 Agent 重写结果跳转阅读器）
  @override
  Future<Novel?> getNovelByUrl(String novelUrl) async {
    if (isWebPlatform) {
      return null;
    }

    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'bookshelf',
      where: 'url = ?',
      whereArgs: [novelUrl],
      limit: 1,
    );

    if (maps.isEmpty) {
      return null;
    }

    return Novel.fromMap(maps[0]);
  }

  /// 创建新小说（用于同步下载时创建不存在的书）
  @override
  Future<Novel> createNovel({
    required String title,
    required String author,
    String? description,
    String? coverUrl,
    String? backgroundSetting,
  }) async {
    final novel = Novel(
      title: title,
      author: author,
      url: title, // 使用 title 作为 url（同步匹配用）
      coverUrl: coverUrl,
      description: description,
      backgroundSetting: backgroundSetting,
    );
    await addToBookshelf(novel);
    return novel;
  }

  /// 单事务删除小说、绑定文字游戏/会话与整片番外森林。
  @override
  Future<void> removeNovelCascade(
    String storedUrl,
    List<({int id, int sessionId})> expectedGames,
  ) {
    return guard('novel.removeNovelCascade', () async {
      final db = await database;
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

        final boundRows = await txn.query(
          'text_games',
          columns: ['id', 'chatSessionId'],
          where: 'sourceNovelId = ?',
          whereArgs: [novelId],
        );
        final expected = expectedGames.toSet();
        for (final row in boundRows) {
          final identity = (
            id: row['id'] as int,
            sessionId: row['chatSessionId'] as int,
          );
          if (!expected.contains(identity)) {
            throw StateError('文字游戏绑定关系已变化，请重试');
          }
        }

        for (final row in boundRows) {
          await txn.delete(
            'chat_sessions',
            where: 'id = ?',
            whereArgs: [row['chatSessionId']],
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
      LoggerService.instance.i(
        '事务删除小说及关联数据: url=$storedUrl',
        category: LogCategory.database,
        tags: ['novel', 'remove_cascade', 'success'],
      );
    });
  }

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

  // ========== ID-based 查询方法（Agent 工具用） ==========

  /// 根据 ID 查询小说
  ///
  /// 走 [Novel.fromMap] 单一映射源（含 v58 番外三列 isSideStory /
  /// anchorNovelUrl / anchorChapterUrl）——此前手工映射漏掉番外列，
  /// 番外行经本方法读出 isSideStory 恒 false，sideStoryId 寻址校验会误拒。
  @override
  Future<Novel?> getNovelById(int id) async {
    if (isWebPlatform) return null;
    final db = await database;
    final maps = await db.query(
      'bookshelf',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return Novel.fromMap(maps.first);
  }

  /// 根据 ID 获取小说 URL（内部 ID→URL 解析用）
  @override
  Future<String?> getNovelUrlById(int id) async {
    final db = await database;
    final maps = await db.query(
      'bookshelf',
      columns: ['url'],
      where: 'id = ?',
      whereArgs: [id],
    );
    if (maps.isEmpty) return null;
    return maps.first['url'] as String;
  }

  /// 根据 ID 更新小说背景设定（解析 URL 后委托 updateBackgroundSetting）
  @override
  Future<int> updateBackgroundSettingById(int id, String? setting) async {
    final novelUrl = await getNovelUrlById(id);
    if (novelUrl == null) return 0;
    return updateBackgroundSetting(novelUrl, setting);
  }

  /// 根据 ID 更新小说封面媒体 ID
  @override
  Future<int> updateCoverMediaIdById(int id, String? mediaId) async {
    if (isWebPlatform) {
      return 0;
    }

    return guard(
      'novel.updateCoverMediaIdById',
      () async {
        final db = await database;
        return await db.update(
          'bookshelf',
          {'coverMediaId': mediaId},
          where: 'id = ?',
          whereArgs: [id],
        );
      },
      message: (e) => '更新封面失败: id=$id - $e',
      category: LogCategory.database,
      tags: ['novel', 'cover', 'failed'],
    );
  }

  /// 根据 URL 更新小说封面媒体 ID
  ///
  /// 书架页 UI 清封面用（`getNovelsByBookshelf` 返回的 Novel 不含 id，
  /// UI 只能拿到 url）。与 [updateCoverMediaIdById] 等价，定位键不同。
  @override
  Future<int> updateCoverMediaIdByUrl(String novelUrl, String? mediaId) async {
    if (isWebPlatform) {
      return 0;
    }

    return guard(
      'novel.updateCoverMediaIdByUrl',
      () async {
        final db = await database;
        return await db.update(
          'bookshelf',
          {'coverMediaId': mediaId},
          where: 'url = ?',
          whereArgs: [novelUrl],
        );
      },
      message: (e) => '更新封面失败: url=$novelUrl - $e',
      category: LogCategory.database,
      tags: ['novel', 'cover', 'failed'],
    );
  }

  /// 根据 URL 更新小说封面图 URL（chapter_list_js 抓取回填用）
  ///
  /// coverUrl 为 null/空 → 不写入（保留原值，避免误清空已有人工封面）。
  /// 不影响 coverMediaId（与 AI 生成的封面媒体互不干扰）。
  @override
  Future<int> updateCoverUrlByUrl(String novelUrl, String? coverUrl) async {
    if (isWebPlatform) {
      return 0;
    }
    final cleaned = coverUrl?.trim();
    if (cleaned == null || cleaned.isEmpty) {
      return 0;
    }
    return guard(
      'novel.updateCoverUrlByUrl',
      () async {
        final db = await database;
        return await db.update(
          'bookshelf',
          {'coverUrl': cleaned},
          where: 'url = ?',
          whereArgs: [novelUrl],
        );
      },
      message: (e) => '更新封面URL失败: url=$novelUrl - $e',
      category: LogCategory.database,
      tags: ['novel', 'cover-url', 'failed'],
    );
  }
}
