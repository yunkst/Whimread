import 'package:sqflite/sqflite.dart';

import '../services/media/media_types.dart';
import 'base_repository.dart';

/// `media_items` 表的数据访问边界。
class MediaRepository extends BaseRepository {
  MediaRepository({required super.dbConnection});

  static const String _table = 'media_items';

  Future<MediaItem?> getItem(String mediaId) {
    return guard('media.getItem', () async {
      final db = await database;
      final rows = await db.query(
        _table,
        where: 'mediaId = ?',
        whereArgs: [mediaId],
        limit: 1,
      );
      return rows.isEmpty ? null : MediaItem.fromMap(rows.first);
    });
  }

  Future<void> insert(Map<String, Object?> values) {
    return guard('media.insert', () async {
      final db = await database;
      await db.insert(
        _table,
        values,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  Future<void> delete(String mediaId) {
    return guard('media.delete', () async {
      final db = await database;
      await db.delete(_table, where: 'mediaId = ?', whereArgs: [mediaId]);
    });
  }

  Future<List<MediaItem>> listAll() {
    return guard('media.listAll', () async {
      final db = await database;
      final rows = await db.query(_table, orderBy: 'lastAccessedAt DESC');
      return rows.map(MediaItem.fromMap).toList();
    });
  }

  Future<void> touchAccess(String mediaId) {
    return guard('media.touchAccess', () async {
      final db = await database;
      await db.update(
        _table,
        {'lastAccessedAt': DateTime.now().millisecondsSinceEpoch},
        where: 'mediaId = ?',
        whereArgs: [mediaId],
      );
    });
  }
}
