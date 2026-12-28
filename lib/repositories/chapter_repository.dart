import 'dart:collection';
import 'dart:math';
import 'package:sqflite/sqflite.dart';
import '../models/chapter.dart';
import '../models/chapter_version.dart';
import '../models/search_result.dart';
import '../services/logger_service.dart';
import '../utils/custom_id_generator.dart';
import 'base_repository.dart';
import '../core/interfaces/repositories/i_chapter_repository.dart';
import '../core/interfaces/repositories/i_chapter_version_repository.dart';
import '../core/interfaces/repositories/i_paragraph_annotation_repository.dart';
import '../core/interfaces/repositories/i_reader_mark_repository.dart';
import '../core/interfaces/repositories/i_reader_bookmark_repository.dart';

/// 章节写操作接口（仅 [ChapterMutationNotifier] 持有）。
///
/// 与 `IBookshelfWriter` 同构：把 [IChapterRepository] 的写方法迁到本内部接口，
/// 普通 provider 通过 `IChapterRepository` 类型拿不到写能力 → 编译期阻止绕过
/// Notifier 直接写库（正是「agent 写完章节列表不刷新」bug 的根因）。
///
/// 7 个原写方法 + 2 个事务方法（[createCustomChapterWithShift] /
/// [deleteChapterAndReindex]），事务方法把多次独立 DB 调用合并为单个
/// `db.transaction`，修原子性缺陷。
abstract interface class IChapterWriter {
  // ===== chapter_cache 表 =====
  Future<int> cacheChapter(String novelUrl, Chapter chapter, String content);
  Future<int> updateChapterContent(String chapterUrl, String content,
      {String source = 'edit'});
  Future<int> deleteCachedChapters(String novelUrl);

  // ===== novel_chapters 表（部分跨两表）=====
  /// 以一次抓取的目录为准写入章节列表（未返回的站点章节目录项移除）。
  Future<void> cacheNovelChapters(String novelUrl, List<Chapter> chapters);
  Future<void> updateChaptersOrder(String novelUrl, List<Chapter> chapters);
  Future<void> markChapterAsRead(String novelUrl, String chapterUrl);

  // ===== 事务方法（合并多次独立 DB 调用，原子化）=====
  /// 在 [insertIndex] 位置插入新章节：单事务内先 shift 后续索引 +1 再 insert 两表。
  ///
  /// 替代「先 shift 后续索引腾位、再分别 insert 两表」的多次独立事务写法
  /// ——后者若 shift 成功后 insert 失败会留下 chapterIndex 空洞。
  /// [insertIndex] 为 null 时追加到末尾（内部走 MAX+1，无需 shift）。
  Future<int> createCustomChapterWithShift(
    String novelUrl,
    String title,
    String content, [
    int? insertIndex,
  ]);

  /// 删除章节并把剩余章节的 chapterIndex 连续化：单事务内 delete 两表 + reindex。
  ///
  /// 替代「delete 两表 + 重查列表 + 全量重写列表」三步——原子化，
  /// 避免删除后未重排留下索引缺口。
  Future<void> deleteChapterAndReindex(String novelUrl, String chapterUrl);
}

/// 章节数据仓库
///
/// 负责章节内容缓存、章节列表管理和用户自定义章节的数据库操作
class ChapterRepository extends BaseRepository
    implements IChapterRepository, IChapterWriter {
  /// 全文搜索单次返回的最大命中行数（内存护栏，防常见字命中全书 OOM）
  static const int _kSearchMaxRows = 200;

  /// 全文搜索单章记录的最大匹配位置数
  static const int _kSearchMaxPositionsPerRow = 20;

  /// 全文搜索结果摘要窗口在匹配区间前后保留的字符数
  static const int _kSearchSnippetPadding = 60;

  final IChapterVersionRepository _versionRepo;

  /// 可选：段落标注仓库，章节/小说缓存删除时级联清理标注。
  /// 可空以保持既有构造调用（测试）兼容。
  final IParagraphAnnotationRepository? _annotationRepo;

  /// 可选：划词标注/阅读书签仓库（UI 2.0 P2），删除时级联清理。
  final IReaderMarkRepository? _readerMarkRepo;
  final IReaderBookmarkRepository? _readerBookmarkRepo;

  /// 构造函数 - 通过依赖注入接收数据库连接和版本仓库
  ChapterRepository({
    required super.dbConnection,
    required IChapterVersionRepository versionRepo,
    IParagraphAnnotationRepository? annotationRepo,
    IReaderMarkRepository? readerMarkRepo,
    IReaderBookmarkRepository? readerBookmarkRepo,
  })  : _versionRepo = versionRepo,
        _annotationRepo = annotationRepo,
        _readerMarkRepo = readerMarkRepo,
        _readerBookmarkRepo = readerBookmarkRepo;

  // 内存状态管理
  // 使用 LinkedHashSet 实现 LRU 淘汰：新访问的条目移到末尾，淘汰时从头部移除
  final LinkedHashSet<String> _cachedInMemory = LinkedHashSet<String>();
  static const int _maxMemoryCacheSize = 1000;

  /// 检查章节是否已缓存（内存优先）
  @override
  Future<bool> isChapterCached(String chapterUrl) async {
    if (_cachedInMemory.contains(chapterUrl)) {
      return true;
    }

    final content = await getCachedChapter(chapterUrl);
    if (content != null && content.isNotEmpty) {
      _addCachedInMemory(chapterUrl);
      return true;
    }

    return false;
  }

  /// 批量检查缓存状态，返回未缓存的章节URL列表
  @override
  Future<List<String>> filterUncachedChapters(List<String> chapterUrls) async {
    // 单次批量查询代替逐 URL 调 isChapterCached（后者未命中时还会
    // SELECT 整章正文判断存在性，全书预加载场景是 N+1 查询）。
    // 返回语义保持不变：按入参顺序输出未缓存的 URL 子集，重复项原样保留。
    final status = await getChaptersCacheStatus(chapterUrls);
    return [
      for (final url in chapterUrls)
        if (status[url] != true) url,
    ];
  }

  /// 批量查询章节缓存状态
  @override
  Future<Map<String, bool>> getChaptersCacheStatus(
      List<String> chapterUrls) async {
    if (chapterUrls.isEmpty) return {};

    // 失败必须上抛：返回 {} 会让调用方把"查询失败"当成"全部未缓存"，
    // 触发整本书重抓（2026-09 审查 P2）——guard 记日志后 rethrow。
    return guard(
      'chapter.getChaptersCacheStatus',
      () async {
        final db = await database;

        // 去重后分批查询：部分设备 SQLite 主机变量上限为 999，全书章节
        // 一次性 IN 查询可能超限，按 500 一批拆分（去重不影响返回语义）。
        const batchSize = 500;
        final uniqueUrls = chapterUrls.toSet().toList();

        final Map<String, bool> statusMap = {};
        for (var i = 0; i < uniqueUrls.length; i += batchSize) {
          final batchUrls =
              uniqueUrls.sublist(i, min(i + batchSize, uniqueUrls.length));
          final placeholders = List.filled(batchUrls.length, '?').join(',');

          final results = await db.rawQuery('''
          SELECT chapterUrl
          FROM chapter_cache
          WHERE chapterUrl IN ($placeholders)
        ''', batchUrls);

          for (final row in results) {
            final chapterUrl = row['chapterUrl'] as String;
            statusMap[chapterUrl] = true;
            _addCachedInMemory(chapterUrl);
          }
        }

        for (final url in chapterUrls) {
          statusMap.putIfAbsent(url, () => false);
        }

        return statusMap;
      },
      message: (e) => '批量查询章节缓存状态失败: $e',
      category: LogCategory.database,
      tags: ['chapter', 'cache', 'batch_query_failed'],
    );
  }

  /// 缓存章节内容
  @override
  Future<int> cacheChapter(String novelUrl, Chapter chapter, String content) {
    return guard(
      'chapter.cacheChapter',
      () async {
        final db = await database;
        return db.transaction<int>((txn) async {
          final oldRows = await txn.query(
            'chapter_cache',
            columns: ['id', 'content'],
            where: 'chapterUrl = ?',
            whereArgs: [chapter.url],
            limit: 1,
          );
          final int result;
          if (oldRows.isEmpty) {
            result = await txn.insert(
              'chapter_cache',
              {
                'novelUrl': novelUrl,
                'chapterUrl': chapter.url,
                'title': chapter.title,
                'content': content,
                'chapterIndex': chapter.chapterIndex,
                'cachedAt': DateTime.now().millisecondsSinceEpoch,
              },
            );
          } else {
            final oldContent = oldRows.first['content'] as String?;
            if (oldContent != null &&
                oldContent.isNotEmpty &&
                oldContent != content) {
              await _versionRepo.saveVersion(
                ChapterVersion(
                  chapterUrl: chapter.url,
                  content: oldContent,
                  source: 'refresh',
                  createdAt: DateTime.now().millisecondsSinceEpoch,
                  contentLength: oldContent.length,
                ),
                executor: txn,
              );
              await _versionRepo.evictOldestVersions(chapter.url,
                  maxCount: 5, executor: txn);
            }
            result = oldRows.first['id'] as int;
            await txn.update(
              'chapter_cache',
              {
                'novelUrl': novelUrl,
                'title': chapter.title,
                'content': content,
                'chapterIndex': chapter.chapterIndex,
                'cachedAt': DateTime.now().millisecondsSinceEpoch,
              },
              where: 'id = ?',
              whereArgs: [result],
            );
          }
          _addCachedInMemory(chapter.url);
          return result;
        });
      },
      message: (e) => '缓存章节内容失败: ${chapter.title} - $e',
      category: LogCategory.database,
      tags: ['chapter', 'cache', 'failed'],
    );
  }

  /// 更新章节内容
  ///
  /// 在覆盖之前自动将旧内容保存为历史版本，
  /// 然后执行版本淘汰（每章最多保留 5 个版本）。
  ///
  /// [chapterUrl] 章节URL
  /// [content] 新内容
  /// [source] 版本来源：'edit'（用户编辑）| 'ai_rewrite'（AI改写）| 'restore'（还原操作）
  @override
  Future<int> updateChapterContent(String chapterUrl, String content,
      {String source = 'edit'}) async {
    final db = await database;

    // 读旧内容 → 存版本 → 淘汰 → 更新正文，四步同一事务提交：
    // 旧实现分离执行，中途失败会残留与正文不符的"幽灵版本"，
    // 或版本写入失败中断导致用户编辑丢失（2026-09 审查 P2）。
    return db.transaction<int>((txn) async {
      // 1. 读取旧内容
      final oldRows = await txn.query(
        'chapter_cache',
        columns: ['content'],
        where: 'chapterUrl = ?',
        whereArgs: [chapterUrl],
      );

      // 2. 如果旧内容存在且与新内容不同，保存到版本表
      if (oldRows.isNotEmpty) {
        final oldContent = oldRows.first['content'] as String?;
        if (oldContent != null &&
            oldContent.isNotEmpty &&
            oldContent != content) {
          await _versionRepo.saveVersion(
            ChapterVersion(
              chapterUrl: chapterUrl,
              content: oldContent,
              source: source,
              createdAt: DateTime.now().millisecondsSinceEpoch,
              contentLength: oldContent.length,
            ),
            executor: txn,
          );
          // 3. 版本淘汰
          await _versionRepo.evictOldestVersions(chapterUrl,
              maxCount: 5, executor: txn);
        }
      }

      // 4. 执行原有的 UPDATE
      final affected = await txn.update(
        'chapter_cache',
        {
          'content': content,
          'cachedAt': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'chapterUrl = ?',
        whereArgs: [chapterUrl],
      );
      LoggerService.instance.i(
        '更新章节内容: $chapterUrl (len=${content.length})',
        category: LogCategory.database,
        tags: ['chapter', 'update_content'],
      );
      return affected;
    });
  }

  /// 获取缓存的章节内容
  @override
  Future<String?> getCachedChapter(String chapterUrl) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'chapter_cache',
      where: 'chapterUrl = ?',
      whereArgs: [chapterUrl],
    );

    if (maps.isNotEmpty) {
      return maps.first['content'] as String;
    }
    return null;
  }

  /// 删除小说的所有缓存章节
  ///
  /// 仅删除 `chapter_cache` 正文缓存与内存缓存。划词标注、想法、书签、
  /// 段落标注与章节版本属于用户个人数据，不随「清除缓存」删除
  /// （2026-12-23 质量审计：此前会静默永久删除批注/书签/版本历史）。
  @override
  Future<int> deleteCachedChapters(String novelUrl) {
    return guard(
      'chapter.deleteCachedChapters',
      () async {
        // 先查询该小说的所有章节URL，用于清理内存缓存
        final db = await database;
        final urls = await db.query(
          'chapter_cache',
          columns: ['chapterUrl'],
          where: 'novelUrl = ?',
          whereArgs: [novelUrl],
        );
        for (final row in urls) {
          _removeFromMemoryCache(row['chapterUrl'] as String);
        }

        final deleted = await db.delete(
          'chapter_cache',
          where: 'novelUrl = ?',
          whereArgs: [novelUrl],
        );
        LoggerService.instance.i(
          '删除小说所有缓存章节: novelUrl=$novelUrl count=$deleted',
          category: LogCategory.database,
          tags: ['chapter', 'cache', 'delete_all'],
        );
        return deleted;
      },
      message: (e) => '删除小说所有缓存章节失败: novelUrl=$novelUrl - $e',
      category: LogCategory.database,
      tags: ['chapter', 'cache', 'delete_all', 'failed'],
    );
  }

  /// 缓存小说章节列表——以本次抓取的目录为准
  ///
  /// 批量导入章节列表元数据到 novel_chapters 表。
  /// - 如果章节有 chapterIndex，使用章节自身的索引
  /// - 如果没有，使用列表顺序作为备用索引
  /// - 库中属于本小说、本次未返回、且非用户插入的**目录项**视为站点已下架，
  ///   从 novel_chapters 移除。只增不删的话，一旦别的小说的目录被错误写进来
  ///   （页面地址取错、headless 串页），之后刷新多少次都清不掉，还会按序号
  ///   与本书章节交错。
  /// - 只移除目录项，不动 chapter_cache 正文与划词标注/书签等个人数据
  ///   （比手动删章 [deleteChapterAndReindex] 保守）：抓取偶发截断时目录
  ///   暂时变短，下一次完整抓取即恢复，离线正文不会跟着丢。
  /// - 用户插入的章节（[Chapter.isUserInserted]）始终保留。
  /// - 空列表不下结论（调用方拿到空结果不应清空目录），直接返回。
  @override
  Future<void> cacheNovelChapters(
      String novelUrl, List<Chapter> chapters) async {
    if (chapters.isEmpty) return;
    final db = await database;

    // Android 7–9 自带 SQLite 低于 3.24，不支持 UPSERT。先在事务内一次读出
    // 已有章节映射，再逐条 insert/update，避免 N+1 查询。
    var prunedCount = 0;
    await db.transaction((txn) async {
      final existingRows = await txn.query(
        'novel_chapters',
        columns: ['id', 'chapterUrl', 'isUserInserted'],
        where: 'novelUrl = ?',
        whereArgs: [novelUrl],
      );
      final existingByUrl = <String, Map<String, Object?>>{
        for (final row in existingRows) row['chapterUrl'] as String: row,
      };

      final fetchedUrls = <String>{};
      for (var i = 0; i < chapters.length; i++) {
        final chapter = chapters[i];
        final chapterIndex = chapter.chapterIndex ?? i;
        final existing = existingByUrl[chapter.url];
        fetchedUrls.add(chapter.url);
        if (existing == null) {
          final id = await txn.insert('novel_chapters', {
            'novelUrl': novelUrl,
            'chapterUrl': chapter.url,
            'title': chapter.title,
            'chapterIndex': chapterIndex,
            'isUserInserted': chapter.isUserInserted ? 1 : 0,
          });
          existingByUrl[chapter.url] = {'id': id, 'chapterUrl': chapter.url};
        } else {
          await txn.update(
            'novel_chapters',
            {
              'title': chapter.title,
              'chapterIndex': chapterIndex,
            },
            where: 'id = ?',
            whereArgs: [existing['id']],
          );
        }
      }

      // 本次未返回的站点章节：目录项移除（用户插入的保留）
      for (final row in existingRows) {
        final chapterUrl = row['chapterUrl'] as String;
        if (fetchedUrls.contains(chapterUrl) || row['isUserInserted'] == 1) {
          continue;
        }
        await txn.delete(
          'novel_chapters',
          where: 'novelUrl = ? AND chapterUrl = ?',
          whereArgs: [novelUrl, chapterUrl],
        );
        prunedCount++;
      }

      // 重排与写入同一事务，失败时全部回滚，避免“列表已提交但索引未整理”。
      await _reindexChapters(txn, novelUrl);
    });

    LoggerService.instance.i(
      '缓存章节列表: novelUrl=$novelUrl count=${chapters.length}'
      '${prunedCount > 0 ? ' pruned=$prunedCount' : ''}',
      category: LogCategory.database,
      tags: ['chapter', 'cache_list'],
    );
  }

  /// 获取缓存的章节列表
  ///
  /// 不返回章节正文：本查询是章节列表 UI 的数据源，正文列只为推导
  /// isCached 布尔值，若 LEFT JOIN 拉取 cc.content 会把整本小说文本
  /// 一次性载入内存（全本缓存时几十 MB）。改用 CASE WHEN 仅返回标志位。
  /// 需要正文的单章路径走 [getCachedChapter]。
  @override
  Future<List<Chapter>> getCachedNovelChapters(String novelUrl) async {
    final db = await database;

    final List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT
        nc.id, nc.novelUrl, nc.chapterUrl, nc.title,
        nc.chapterIndex, nc.isUserInserted, nc.insertedAt,
        nc.readAt,
        CASE WHEN cc.chapterUrl IS NULL THEN 0 ELSE 1 END AS isCached
      FROM novel_chapters nc
      LEFT JOIN chapter_cache cc ON nc.chapterUrl = cc.chapterUrl
      WHERE nc.novelUrl = ?
      ORDER BY nc.chapterIndex ASC
    ''', [novelUrl]);

    return List.generate(maps.length, (i) {
      return Chapter(
        id: maps[i]['id'] as int?,
        title: maps[i]['title'],
        url: maps[i]['chapterUrl'],
        content: '',
        isCached: maps[i]['isCached'] == 1,
        chapterIndex: maps[i]['chapterIndex'],
        isUserInserted: maps[i]['isUserInserted'] == 1,
        readAt: maps[i]['readAt'] as int?,
      );
    });
  }

  /// 在 [executor] 上把 [novelUrl] 的章节索引连续化为 0..N-1
  ///（按 chapterIndex ASC 重查后 batch update，id 定位）。
  ///
  /// 复用点：cacheNovelChapters 后的整理、deleteChapterAndReindex 的
  /// 事务内重排。必须在调用方写操作所在的同一事务执行器上运行——
  /// 「重排在 delete 之后查」的顺序耦合依赖这一点。
  Future<void> _reindexChapters(
      DatabaseExecutor executor, String novelUrl) async {
    final chapters = await executor.query(
      'novel_chapters',
      columns: ['id', 'chapterUrl'],
      where: 'novelUrl = ?',
      whereArgs: [novelUrl],
      orderBy: 'chapterIndex ASC',
    );

    final batch = executor.batch();
    for (var i = 0; i < chapters.length; i++) {
      final chapterUrl = chapters[i]['chapterUrl'] as String;
      batch.update(
        'novel_chapters',
        {'chapterIndex': i},
        where: 'id = ?',
        whereArgs: [chapters[i]['id']],
      );
      // 同步章节缓存/批注/书签里的 chapterIndex 快照，避免删章后
      // 「书签·笔记」列表的章序号与 chapterIndex 排序漂移。
      batch.update(
        'chapter_cache',
        {'chapterIndex': i},
        where: 'chapterUrl = ?',
        whereArgs: [chapterUrl],
      );
      batch.update(
        'reader_marks',
        {'chapterIndex': i},
        where: 'chapterUrl = ?',
        whereArgs: [chapterUrl],
      );
      batch.update(
        'reader_bookmarks',
        {'chapterIndex': i},
        where: 'chapterUrl = ?',
        whereArgs: [chapterUrl],
      );
    }
    await batch.commit(noResult: true);
  }

  /// 将章节URL添加到内存缓存（LRU淘汰策略）
  ///
  /// 使用 LinkedHashSet 实现 LRU：
  /// - 已存在的条目会被移除后重新添加（移到末尾，表示最近访问）
  /// - 超过容量时从头部移除最久未访问的条目
  void _addCachedInMemory(String chapterUrl) {
    // 如果已存在，先移除（LinkedHashSet 不会改变已存在元素的顺序）
    _cachedInMemory.remove(chapterUrl);

    // 超过容量时，淘汰最久未访问的条目（头部）
    if (_cachedInMemory.length >= _maxMemoryCacheSize) {
      final oldest = _cachedInMemory.first;
      _cachedInMemory.remove(oldest);
      LoggerService.instance.d(
        'LRU淘汰内存缓存条目: $oldest (当前${_cachedInMemory.length}条)',
        category: LogCategory.cache,
        tags: ['memory', 'lru-evict'],
      );
    }

    _cachedInMemory.add(chapterUrl);
  }

  /// 从内存缓存中移除章节URL
  void _removeFromMemoryCache(String chapterUrl) {
    _cachedInMemory.remove(chapterUrl);
  }

  /// 标记章节为已读
  ///
  /// [novelUrl] 小说URL
  /// [chapterUrl] 章节URL
  @override
  Future<void> markChapterAsRead(String novelUrl, String chapterUrl) {
    // 高频操作失败必须可见（每次翻页都触发）
    return guard(
      'chapter.markChapterAsRead',
      () async {
        final db = await database;

        await db.update(
          'novel_chapters',
          {'readAt': DateTime.now().millisecondsSinceEpoch},
          where: 'novelUrl = ? AND chapterUrl = ?',
          whereArgs: [novelUrl, chapterUrl],
        );
      },
      message: (e) => '标记已读失败: novelUrl=$novelUrl chapterUrl=$chapterUrl - $e',
      category: LogCategory.database,
      tags: ['chapter', 'mark_read', 'failed'],
    );
  }

  /// 获取小说的总章节数
  ///
  /// [novelUrl] 小说URL
  /// 返回 novel_chapters 表中的章节总数
  @override
  Future<int> getTotalChaptersCount(String novelUrl) async {
    final db = await database;

    final result = await db.rawQuery(
      'SELECT COUNT(*) as count FROM novel_chapters WHERE novelUrl = ?',
      [novelUrl],
    );

    return Sqflite.firstIntValue(result) ?? 0;
  }

  /// 批量获取多本小说的缓存/总章节数（单条 GROUP BY 查询）。
  ///
  /// 供书架页统计使用：替代「每本小说 2 条串行 COUNT」的 N+1 模式，
  /// N 本小说从 2N 次往返降为 1 次。结果中缺失的 url 表示该小说无章节记录。
  @override
  Future<Map<String, ({int cached, int total})>> getChapterCountsForNovels(
    List<String> novelUrls,
  ) async {
    if (novelUrls.isEmpty) return {};
    final db = await database;

    final placeholders = List.filled(novelUrls.length, '?').join(',');
    final rows = await db.rawQuery('''
      SELECT
        nc.novelUrl AS novelUrl,
        (SELECT COUNT(*) FROM chapter_cache cc
          WHERE cc.novelUrl = nc.novelUrl) AS cached,
        COUNT(*) AS total
      FROM novel_chapters nc
      WHERE nc.novelUrl IN ($placeholders)
      GROUP BY nc.novelUrl
    ''', novelUrls);

    final result = <String, ({int cached, int total})>{};
    for (final row in rows) {
      result[row['novelUrl'] as String] = (
        cached: row['cached'] as int? ?? 0,
        total: row['total'] as int? ?? 0,
      );
    }
    return result;
  }

  /// 更新章节顺序
  ///
  /// [novelUrl] 小说URL
  /// [chapters] 要排序的章节列表
  ///
  /// 批量更新章节的索引值，用于章节重排序功能
  @override
  Future<void> updateChaptersOrder(
      String novelUrl, List<Chapter> chapters) async {
    final db = await database;

    // 使用事务批量更新章节索引（用 batch 减少事务内 IO 开销）。
    // 同步 chapter_cache / reader_marks / reader_bookmarks 的 chapterIndex
    // 快照，避免重排后书签·笔记的章序号错位。
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (var i = 0; i < chapters.length; i++) {
        final url = chapters[i].url;
        batch.update(
          'novel_chapters',
          {'chapterIndex': i},
          where: 'novelUrl = ? AND chapterUrl = ?',
          whereArgs: [novelUrl, url],
        );
        batch.update(
          'chapter_cache',
          {'chapterIndex': i},
          where: 'novelUrl = ? AND chapterUrl = ?',
          whereArgs: [novelUrl, url],
        );
        batch.update(
          'reader_marks',
          {'chapterIndex': i},
          where: 'novelUrl = ? AND chapterUrl = ?',
          whereArgs: [novelUrl, url],
        );
        batch.update(
          'reader_bookmarks',
          {'chapterIndex': i},
          where: 'novelUrl = ? AND chapterUrl = ?',
          whereArgs: [novelUrl, url],
        );
      }
      await batch.commit(noResult: true);
    });

    LoggerService.instance.i(
      '章节顺序更新成功: ${chapters.length}个章节',
      category: LogCategory.cache,
      tags: ['chapter', 'reorder', 'success'],
    );
  }

  /// 搜索缓存章节内容（章节正文 + 章节标题）
  ///
  /// [keyword] 搜索关键词
  /// [novelUrl] 可选的小说URL，用于限制搜索范围
  ///
  /// 返回命中的章节列表及是否被行数上限截断。
  ///
  /// 命中判定：关键词出现在**正文或章节标题**任一即算命中（此前只搜正文，
  /// 与搜索页「支持搜索章节标题和内容」文案不符——标题里的词搜不到）。
  /// 仅标题命中的章照样返回，此时 matchPositions 为空、titleMatched=true。
  ///
  /// 内存护栏（防止搜常见字命中全书导致 OOM）：
  /// - 命中行数上限 [_kSearchMaxRows]（SQL LIMIT），超量时 truncated=true
  /// - 每章最多记录 [_kSearchMaxPositionsPerRow] 个匹配位置
  /// - content 只携带覆盖已记录匹配的窗口文本（前后各留
  ///   [_kSearchSnippetPadding] 字符），匹配位置重基到窗口坐标系——
  ///   消费方（搜索页 context 渲染、agent search_in_chapters 片段切片）
  ///   均以 content + matchPositions 的相对坐标为准；需要整章坐标时用
  ///   [ChapterSearchResult.contentOffsetBase] 还原
  @override
  Future<ChapterSearchResultSet> searchInCachedContent(
    String keyword, {
    String? novelUrl,
  }) {
    return guard(
      'chapter.searchInCachedContent',
      () async {
        final db = await database;

        // 构建 SQL 查询（标题与正文任一命中即入结果集）
        String sql = '''
        SELECT
          cc.novelUrl,
          b.title as novelTitle,
          b.author as novelAuthor,
          cc.chapterUrl,
          cc.title as chapterTitle,
          cc.chapterIndex,
          cc.content,
          cc.cachedAt
        FROM chapter_cache cc
        LEFT JOIN bookshelf b ON cc.novelUrl = b.url
        WHERE (cc.content LIKE ? OR cc.title LIKE ?)
      ''';

        List<dynamic> args = ['%$keyword%', '%$keyword%'];

        // 如果提供了小说URL，添加过滤条件
        if (novelUrl != null && novelUrl.isNotEmpty) {
          sql += ' AND cc.novelUrl = ?';
          args.add(novelUrl);
        }

        // 限制为常量参数（无注入面）；排序后取前 N 行
        sql += ' ORDER BY cc.novelUrl, cc.chapterIndex ASC';
        sql += ' LIMIT $_kSearchMaxRows';

        final results = await db.rawQuery(sql, args);

        // 构建搜索结果列表
        final searchResults = <ChapterSearchResult>[];
        final keywordLower = keyword.toLowerCase();

        for (final row in results) {
          final content = row['content'] as String;
          final contentLower = content.toLowerCase();
          final chapterTitle = row['chapterTitle'] as String;
          final titleMatched =
              chapterTitle.toLowerCase().contains(keywordLower);

          // 查找匹配位置（每章上限 _kSearchMaxPositionsPerRow）
          final matchPositions = <MatchPosition>[];
          var minStart = -1;
          var maxEnd = -1;
          int index = 0;

          while (matchPositions.length < _kSearchMaxPositionsPerRow) {
            final pos = contentLower.indexOf(keywordLower, index);
            if (pos == -1) break;

            matchPositions.add(MatchPosition(
              start: pos,
              end: pos + keyword.length,
              matchedText: content.substring(pos, pos + keyword.length),
            ));
            if (minStart < 0 || pos < minStart) minStart = pos;
            if (pos + keyword.length > maxEnd) maxEnd = pos + keyword.length;

            index = pos + keyword.length;
          }

          // 正文未命中（可能仅标题命中，或 SQL/Dart 大小写规则差异）
          if (matchPositions.isEmpty && !titleMatched) continue;

          // 窗口裁剪：只保留覆盖已记录匹配的文本，位置重基到窗口坐标系
          // （仅标题命中时无正文窗口，contentOffsetBase 记 0）
          var windowStart = 0;
          var snippet = '';
          var rebased = matchPositions;
          if (matchPositions.isNotEmpty) {
            windowStart =
                (minStart - _kSearchSnippetPadding).clamp(0, content.length);
            final windowEnd =
                (maxEnd + _kSearchSnippetPadding).clamp(0, content.length);
            snippet = content.substring(windowStart, windowEnd);
            rebased = matchPositions
                .map((p) => MatchPosition(
                      start: p.start - windowStart,
                      end: p.end - windowStart,
                      matchedText: p.matchedText,
                    ))
                .toList();
          }

          searchResults.add(ChapterSearchResult(
            novelUrl: row['novelUrl'] as String,
            novelTitle: row['novelTitle'] as String? ?? '未知小说',
            novelAuthor: row['novelAuthor'] as String? ?? '未知作者',
            chapterUrl: row['chapterUrl'] as String,
            chapterTitle: chapterTitle,
            chapterIndex: row['chapterIndex'] as int? ?? -1,
            content: snippet,
            searchKeywords: [keyword],
            matchPositions: rebased,
            cachedAt: DateTime.fromMillisecondsSinceEpoch(
              row['cachedAt'] as int,
            ),
            titleMatched: titleMatched,
            contentOffsetBase: windowStart,
          ));
        }

        final truncated = results.length >= _kSearchMaxRows;
        LoggerService.instance.i(
          '搜索缓存内容完成: 关键词="$keyword", 结果数=${searchResults.length}'
          '${truncated ? ' (已截断至 $_kSearchMaxRows 行)' : ''}',
          category: LogCategory.database,
          tags: ['search', 'chapter_content'],
        );

        return (results: searchResults, truncated: truncated);
      },
      message: (e) => '搜索缓存内容失败: $e',
      category: LogCategory.database,
      tags: ['search', 'failed'],
    );
  }

  /// 事务：shift 后续索引 + insert 两表。
  ///
  /// [insertIndex] 为 null 时追加到末尾（MAX+1，无需 shift）；
  /// 非 null 时单事务内先 UPDATE 两表 `chapterIndex >= insertIndex` 的行 +1，
  /// 再 INSERT 两表新章节。修「shift 成功 + insert 失败留 chapterIndex 空洞」
  /// 的原子性缺陷（原本是两次独立事务）。
  @override
  Future<int> createCustomChapterWithShift(
    String novelUrl,
    String title,
    String content, [
    int? insertIndex,
  ]) async {
    final db = await database;

    final chapterUrl = CustomIdGenerator.next('custom://chapter/');

    late final int ncId;
    late final int chapterIndex;
    await guard(
      'chapter.createCustomChapterWithShift',
      () async {
        await db.transaction((txn) async {
          if (insertIndex != null) {
            chapterIndex = insertIndex;
            // 显式插入：四张表的章节索引快照必须同步腾位，避免书签/标注错章。
            for (final table in const [
              'novel_chapters',
              'chapter_cache',
              'reader_marks',
              'reader_bookmarks',
            ]) {
              await txn.rawUpdate(
                'UPDATE $table SET chapterIndex = chapterIndex + 1 '
                'WHERE novelUrl = ? AND chapterIndex >= ?',
                [novelUrl, insertIndex],
              );
            }
          } else {
            // MAX 必须在事务内读取，避免并发追加得到相同索引。
            final result = await txn.rawQuery(
              'SELECT MAX(chapterIndex) as maxIndex FROM novel_chapters WHERE novelUrl = ?',
              [novelUrl],
            );
            final maxIndex =
                result.isEmpty ? null : result.first['maxIndex'] as int?;
            chapterIndex = maxIndex == null ? 0 : maxIndex + 1;
          }

          ncId = await txn.insert(
            'novel_chapters',
            {
              'novelUrl': novelUrl,
              'chapterUrl': chapterUrl,
              'title': title,
              'chapterIndex': chapterIndex,
              'isUserInserted': 1,
              'insertedAt': DateTime.now().millisecondsSinceEpoch,
            },
          );

          await txn.insert(
            'chapter_cache',
            {
              'novelUrl': novelUrl,
              'chapterUrl': chapterUrl,
              'title': title,
              'content': content,
              'chapterIndex': chapterIndex,
              'cachedAt': DateTime.now().millisecondsSinceEpoch,
            },
          );
        });
      },
      message: (e) => '事务创建自定义章节失败: novelUrl=$novelUrl title=$title - $e',
      category: LogCategory.database,
      tags: ['chapter', 'custom', 'create_with_shift', 'failed'],
    );

    _addCachedInMemory(chapterUrl);
    LoggerService.instance.i(
      '事务创建自定义章节: $chapterUrl (index=$chapterIndex)',
      category: LogCategory.database,
      tags: ['chapter', 'custom', 'create_with_shift', 'success'],
    );
    return ncId;
  }

  /// 事务：delete 两表 + 剩余章节 chapterIndex 连续化。
  ///
  /// 单事务内先 delete 两表，再 query 剩余章节按 chapterIndex ASC，
  /// batch update 把 chapterIndex 连续化为 0..N-1。修原 executor
  /// 「delete + getCachedNovelChapters + cacheNovelChapters(remaining)」
  /// 三步非原子的缺陷。
  @override
  Future<void> deleteChapterAndReindex(String novelUrl, String chapterUrl) {
    return guard(
      'chapter.deleteChapterAndReindex',
      () async {
        final db = await database;
        await db.transaction((txn) async {
          // 先清理该章关联的个人数据，避免留下孤儿行（2026-12-23 审计）。
          await _versionRepo.deleteByChapter(chapterUrl, executor: txn);
          await _annotationRepo?.deleteByChapter(chapterUrl, executor: txn);
          await _readerMarkRepo?.deleteByChapter(chapterUrl, executor: txn);
          await _readerBookmarkRepo?.deleteForChapter(novelUrl, chapterUrl,
              executor: txn);
          await txn.delete(
            'novel_chapters',
            where: 'novelUrl = ? AND chapterUrl = ?',
            whereArgs: [novelUrl, chapterUrl],
          );
          await txn.delete(
            'chapter_cache',
            where: 'novelUrl = ? AND chapterUrl = ?',
            whereArgs: [novelUrl, chapterUrl],
          );

          // 重排必须在 delete 之后查，避免包含已删行
          await _reindexChapters(txn, novelUrl);
        });

        _removeFromMemoryCache(chapterUrl);
        LoggerService.instance.i(
          '事务删除章节+重排: novelUrl=$novelUrl chapterUrl=$chapterUrl',
          category: LogCategory.database,
          tags: ['chapter', 'custom', 'delete_reindex', 'success'],
        );
      },
      message: (e) =>
          '事务删除章节+重排失败: novelUrl=$novelUrl chapterUrl=$chapterUrl - $e',
      category: LogCategory.database,
      tags: ['chapter', 'custom', 'delete_reindex', 'failed'],
    );
  }
}
