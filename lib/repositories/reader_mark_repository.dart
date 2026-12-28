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
        // 查重 + 更新/插入收进单事务，避免并发 upsert 在无 UNIQUE 约束的
        // 表上插入重复行（同章同段同选区同类型只应有一条）。
        final id = await db.transaction<int>((txn) async {
          final existing = await txn.query(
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
            await txn.update(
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
          final insertedId = await txn.insert(_table, mark.toMap());
          LoggerService.instance.d(
            '新增划词标注: id=$insertedId chapterUrl=${mark.chapterUrl} '
            'index=${mark.paragraphIndex} kind=${mark.kind.code}',
            category: LogCategory.database,
            tags: ['reader_mark', 'upsert'],
          );
          return insertedId;
        });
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
      final affected =
          await db.delete(_table, where: 'id = ?', whereArgs: [id]);
      LoggerService.instance.d(
        '删除划词标注: id=$id affected=$affected',
        category: LogCategory.database,
        tags: ['reader_mark', 'delete'],
      );
      return affected;
    });
  }

  @override
  Future<int> deleteSnapshotForChapter(
    String chapterUrl,
    List<ReaderMark> snapshot, {
    DatabaseExecutor? executor,
  }) {
    return guard('reader_mark.deleteSnapshotForChapter', () async {
      final entries = snapshot.where((mark) => mark.id != null).toList();
      if (entries.isEmpty) return 0;
      final db = executor ?? await database;
      final clauses = <String>[];
      final args = <Object?>[chapterUrl];
      for (final mark in entries) {
        clauses.add('(id = ? AND updatedAt = ?)');
        args.add(mark.id);
        args.add(mark.updatedAt);
      }
      final affected = await db.delete(
        _table,
        where: 'chapterUrl = ? AND (${clauses.join(' OR ')})',
        whereArgs: args,
      );
      LoggerService.instance.d(
        '按快照条件删除章节划词标注: chapterUrl=$chapterUrl '
        'snapshot=${entries.length} count=$affected',
        category: LogCategory.database,
        tags: ['reader_mark', 'delete_by_chapter_snapshot'],
      );
      return affected;
    });
  }

  @override
  Future<int> deleteByChapter(String chapterUrl, {DatabaseExecutor? executor}) {
    return guard('reader_mark.deleteByChapter', () async {
      final db = executor ?? await database;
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
