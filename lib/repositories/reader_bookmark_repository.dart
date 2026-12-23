import 'package:sqflite/sqflite.dart';
import '../models/reader_bookmark.dart';
import '../services/logger_service.dart';
import '../core/interfaces/repositories/i_reader_bookmark_repository.dart';
import 'base_repository.dart';

/// 阅读书签仓库实现
///
/// 按章 toggle：UNIQUE(novelUrl, chapterUrl) 一章一条，
/// upsert 走 ConflictAlgorithm.replace 更新锚点。
class ReaderBookmarkRepository extends BaseRepository
    implements IReaderBookmarkRepository {
  static const String _table = 'reader_bookmarks';

  ReaderBookmarkRepository({required super.dbConnection});

  @override
  Future<List<ReaderBookmark>> getForNovel(String novelUrl) {
    return guard('reader_bookmark.getForNovel', () async {
      final db = await database;
      final maps = await db.query(
        _table,
        where: 'novelUrl = ?',
        whereArgs: [novelUrl],
        orderBy: 'chapterIndex ASC',
      );
      return maps.map((m) => ReaderBookmark.fromMap(m)).toList();
    });
  }

  @override
  Future<ReaderBookmark?> getForChapter(String novelUrl, String chapterUrl) {
    return guard('reader_bookmark.getForChapter', () async {
      final db = await database;
      final maps = await db.query(
        _table,
        where: 'novelUrl = ? AND chapterUrl = ?',
        whereArgs: [novelUrl, chapterUrl],
        limit: 1,
      );
      return maps.isEmpty ? null : ReaderBookmark.fromMap(maps.first);
    });
  }

  @override
  Future<int> upsert(ReaderBookmark bookmark) {
    return guard(
      'reader_bookmark.upsert',
      () async {
        final db = await database;
        final id = await db.insert(
          _table,
          bookmark.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        LoggerService.instance.d(
          '保存阅读书签: chapterUrl=${bookmark.chapterUrl} id=$id',
          category: LogCategory.database,
          tags: ['reader_bookmark', 'upsert'],
        );
        return id;
      },
      message: (e) => '保存阅读书签失败: $e',
      category: LogCategory.database,
      tags: ['reader_bookmark', 'upsert', 'failed'],
    );
  }

  @override
  Future<int> deleteForChapter(String novelUrl, String chapterUrl,
      {DatabaseExecutor? executor}) {
    return guard('reader_bookmark.deleteForChapter', () async {
      final db = executor ?? await database;
      final affected = await db.delete(
        _table,
        where: 'novelUrl = ? AND chapterUrl = ?',
        whereArgs: [novelUrl, chapterUrl],
      );
      LoggerService.instance.d(
        '移除阅读书签: chapterUrl=$chapterUrl affected=$affected',
        category: LogCategory.database,
        tags: ['reader_bookmark', 'delete'],
      );
      return affected;
    });
  }

  @override
  Future<int> deleteByNovel(String novelUrl, {DatabaseExecutor? executor}) {
    return guard('reader_bookmark.deleteByNovel', () async {
      final db = executor ?? await database;
      final affected = await db.delete(
        _table,
        where: 'novelUrl = ?',
        whereArgs: [novelUrl],
      );
      LoggerService.instance.d(
        '删除小说所有阅读书签: novelUrl=$novelUrl count=$affected',
        category: LogCategory.database,
        tags: ['reader_bookmark', 'delete_by_novel'],
      );
      return affected;
    });
  }
}
