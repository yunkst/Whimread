import 'package:sqflite/sqflite.dart';
import '../models/reader_mark.dart';
import '../services/logger_service.dart';
import '../core/interfaces/repositories/i_reader_mark_repository.dart';
import 'base_repository.dart';

/// 划词标注仓库实现（划线/想法/AI 批注）
///
/// 同章同段同选区同类型仅一条（upsert 时按组合键查重更新）；
/// 表结构见 database_migrations.dart v59。
class ReaderMarkRepository extends BaseRepository
    implements IReaderMarkRepository {
  static const String _table = 'reader_marks';

  ReaderMarkRepository({required super.dbConnection});

  @override
  Future<List<ReaderMark>> getForChapter(String chapterUrl) {
    return guard('reader_mark.getForChapter', () async {
      final db = await database;
      final maps = await db.query(
        _table,
        where: 'chapterUrl = ?',
        whereArgs: [chapterUrl],
        orderBy: 'paragraphIndex ASC, updatedAt ASC',
      );
      return maps.map((m) => ReaderMark.fromMap(m)).toList();
    });
  }

  @override
  Future<List<ReaderMark>> getForNovel(String novelUrl) {
    return guard('reader_mark.getForNovel', () async {
      final db = await database;
      final maps = await db.query(
        _table,
        where: 'novelUrl = ?',
        whereArgs: [novelUrl],
        orderBy: 'chapterIndex ASC, paragraphIndex ASC, updatedAt ASC',
      );
      return maps.map((m) => ReaderMark.fromMap(m)).toList();
    });
  }

  @override
  Future<int> upsert(ReaderMark mark) {
    return guard(
      'reader_mark.upsert',
      () async {
        final db = await database;
        // 同章同段同选区同类型 → 视为同一条（更新 note/文本），否则新增
        final existing = await db.query(
          _table,
          where: 'chapterUrl = ? AND paragraphIndex = ? AND '
              'selStart = ? AND selEnd = ? AND kind = ?',
          whereArgs: [
            mark.chapterUrl,
            mark.paragraphIndex,
            mark.selStart,
            mark.selEnd,
            mark.kind.code,
          ],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          final id = existing.first['id'] as int;
          await db.update(
            _table,
            {
              'selectedText': mark.selectedText,
              'note': mark.note,
              'chapterIndex': mark.chapterIndex,
              'updatedAt': mark.updatedAt,
            },
            where: 'id = ?',
            whereArgs: [id],
          );
          LoggerService.instance.d(
            '更新划词标注: id=$id chapterUrl=${mark.chapterUrl} '
            'index=${mark.paragraphIndex} kind=${mark.kind.code}',
            category: LogCategory.database,
            tags: ['reader_mark', 'upsert'],
          );
          return id;
        }
        final id = await db.insert(_table, mark.toMap());
        LoggerService.instance.d(
          '新增划词标注: id=$id chapterUrl=${mark.chapterUrl} '
          'index=${mark.paragraphIndex} kind=${mark.kind.code}',
          category: LogCategory.database,
          tags: ['reader_mark', 'upsert'],
        );
        return id;
      },
      message: (e) => '保存划词标注失败: $e',
      category: LogCategory.database,
      tags: ['reader_mark', 'upsert', 'failed'],
    );
  }

  @override
  Future<int> updateNote(int id, String note) {
    return guard('reader_mark.updateNote', () async {
      final db = await database;
      final affected = await db.update(
        _table,
        {'note': note, 'updatedAt': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [id],
      );
      LoggerService.instance.d(
        '更新划词批注: id=$id affected=$affected',
        category: LogCategory.database,
        tags: ['reader_mark', 'update_note'],
      );
      return affected;
    });
  }

  @override
  Future<int> delete(int id) {
    return guard('reader_mark.delete', () async {
      final db = await database;
      final affected = await db.delete(_table, where: 'id = ?', whereArgs: [id]);
      LoggerService.instance.d(
        '删除划词标注: id=$id affected=$affected',
        category: LogCategory.database,
        tags: ['reader_mark', 'delete'],
      );
      return affected;
    });
  }

  @override
  Future<int> deleteByChapter(String chapterUrl) {
    return guard('reader_mark.deleteByChapter', () async {
      final db = await database;
      final affected = await db.delete(
        _table,
        where: 'chapterUrl = ?',
        whereArgs: [chapterUrl],
      );
      LoggerService.instance.d(
        '删除章节所有划词标注: chapterUrl=$chapterUrl count=$affected',
        category: LogCategory.database,
        tags: ['reader_mark', 'delete_by_chapter'],
      );
      return affected;
    });
  }

  @override
  Future<int> deleteByNovel(String novelUrl, {DatabaseExecutor? executor}) {
    return guard('reader_mark.deleteByNovel', () async {
      final db = executor ?? await database;
      final affected = await db.delete(
        _table,
        where: 'novelUrl = ?',
        whereArgs: [novelUrl],
      );
      LoggerService.instance.d(
        '删除小说所有划词标注: novelUrl=$novelUrl count=$affected',
        category: LogCategory.database,
        tags: ['reader_mark', 'delete_by_novel'],
      );
      return affected;
    });
  }
}
