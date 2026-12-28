import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'backup_models.dart';

/// SQLite 快照生成、备份副本清理、核心表校验与恢复回滚文件管理。
class BackupDatabaseSnapshot {
  static const Set<String> _sqliteFileSuffixes = {'', '-wal', '-shm'};

  static const _requiredDatabaseTables = <String>{
    'bookshelf',
    'novel_chapters',
    'chapter_cache',
    'chapter_versions',
    'characters',
    'character_images',
    'character_relationships',
    'character_revisions',
    'chat_sessions',
    'chat_messages',
    'image_models',
    'llm_configs',
    'media_items',
    'outlines',
    'prompt_tag_categories',
    'prompt_tags',
    'reader_bookmarks',
    'reader_marks',
    'site_scripts',
    'text_games',
    'agent_memory',
  };

  Future<void> createSnapshot(
    Database sourceDb,
    File source,
    File destination,
  ) async {
    final versionRows =
        await sourceDb.rawQuery('SELECT sqlite_version() AS version');
    final version = versionRows.first['version']?.toString() ?? '0.0.0';
    final parts = version.split('.');
    final major = int.tryParse(parts.first) ?? 0;
    final minor = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
    if (major > 3 || (major == 3 && minor >= 27)) {
      await sourceDb.execute('VACUUM INTO ?', [destination.path]);
      return;
    }
    // Android 7–9 的 SQLite < 3.27 不支持 VACUUM INTO：先 checkpoint，
    // 再复制主库。checkpoint 仍 busy 时主库可能继续被写入，必须放弃本次复制。
    final checkpoint =
        await sourceDb.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    final busy = checkpoint.isEmpty ? null : checkpoint.first['busy'];
    if (busy is num && busy != 0) {
      throw const BackupException(
        'database_busy',
        '数据库正忙，请稍后重试备份',
      );
    }
    await source.copy(destination.path);
  }

  Future<void> sanitizeCopy(File file) async {
    Database? db;
    try {
      db = await openDatabase(file.path, singleInstance: false);
      // secure_delete 会清零更新前的页内容，避免明文 Key 残留在 SQLite 空闲页。
      // Android sqflite 把 PRAGMA 查询走 query/rawQuery；execute 会报
      // “Queries can be performed using SQLiteDatabase query or rawQuery methods only”。
      await db.rawQuery('PRAGMA secure_delete = ON');
      final tables = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'llm_configs'");
      if (tables.isNotEmpty) {
        // 历史遗留列可能含旧版明文 Key；备份副本统一清空，安全存储本身不参与备份。
        await db.update('llm_configs', {'api_key': ''},
            where: "trim(ifnull(api_key, '')) != ''");
      }
      await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      // 重建页文件作为第二道保险，不依赖 SQLite 编译期 secure_delete 默认值。
      await db.execute('VACUUM');
    } finally {
      await db?.close();
    }
  }

  Future<void> validateDatabaseFile(
    File file, {
    required int expectedSchemaVersion,
  }) async {
    Database? db;
    try {
      db = await openDatabase(file.path, readOnly: true, singleInstance: false);
      final versionRows = await db.rawQuery('PRAGMA user_version');
      final actual = versionRows.first['user_version'] as int? ?? 0;
      if (actual != expectedSchemaVersion) {
        throw const BackupException('invalid_manifest', '备份清单与数据库实际版本不一致');
      }
      final check = await db.rawQuery('PRAGMA quick_check');
      if (check.isEmpty || check.first.values.first != 'ok') {
        throw const BackupException('corrupt_database', '备份中的数据库完整性校验失败');
      }
      final tables = await db
          .rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'");
      final names = tables
          .map((row) => row['name'] as String?)
          .whereType<String>()
          .toSet();
      final missing = _requiredDatabaseTables.difference(names);
      if (missing.isNotEmpty) {
        throw BackupException(
          'corrupt_database',
          '备份中的数据库缺少必要数据表: ${missing.join(', ')}',
        );
      }
    } on BackupException {
      rethrow;
    } catch (_) {
      throw const BackupException('corrupt_database', '备份中的数据库无法读取或已损坏');
    } finally {
      await db?.close();
    }
  }

  Future<void> verifyReopenedDatabase(Database db) async {
    final tables = await db
        .rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'");
    final names =
        tables.map((row) => row['name'] as String?).whereType<String>().toSet();
    final missing = _requiredDatabaseTables.difference(names);
    if (missing.isNotEmpty) {
      throw BackupException(
        'corrupt_database',
        '恢复后的数据库缺少必要数据表: ${missing.join(', ')}',
      );
    }
    await db.rawQuery('SELECT COUNT(*) FROM bookshelf');
  }

  Future<Directory> createRollbackDirectory({
    required String databasePath,
  }) async {
    final parent =
        Directory(p.join(p.dirname(databasePath), 'backup_rollbacks'));
    await parent.create(recursive: true);
    return Directory(p.join(parent.path,
            'rollback_${DateTime.now().toIso8601String().replaceAll(':', '-')}_${DateTime.now().microsecondsSinceEpoch}'))
        .create(recursive: true);
  }

  Future<void> copyDatabaseFilesTo(
    Directory destination, {
    required String databasePath,
  }) async {
    for (final suffix in _sqliteFileSuffixes) {
      final source = File('$databasePath$suffix');
      if (await source.exists()) {
        await source.copy(p.join(destination.path, 'novel_reader.db$suffix'));
      }
    }
  }

  Future<void> restoreDatabaseFilesFromRollback(RestoreJournal journal) async {
    final savedMain = File(p.join(journal.rollbackPath, 'novel_reader.db'));
    if (!await savedMain.exists()) {
      throw const BackupException(
          'restore_interrupted', '检测到未完成的恢复且回滚副本不可用，已保留当前数据库');
    }
    for (final suffix in _sqliteFileSuffixes) {
      final current = File('${journal.databasePath}$suffix');
      final saved =
          File(p.join(journal.rollbackPath, 'novel_reader.db$suffix'));
      if (!await saved.exists()) continue;
      // 非消耗式恢复：回滚副本必须保留，二次中断后可重复执行。
      final temp = File(
          '${current.path}.rollback-${DateTime.now().microsecondsSinceEpoch}');
      await saved.copy(temp.path);
      if (await current.exists()) await current.delete();
      await temp.rename(current.path);
    }
  }
}

/// 恢复过程日志，用于进程中断后下次启动判断是否需要回滚。
class RestoreJournal {
  static const Set<String> knownPhases = {
    'prepared',
    'installing',
    'installed'
  };

  RestoreJournal({
    required this.databasePath,
    required this.stagedPath,
    required this.rollbackPath,
    required this.previousPreferences,
    required this.phase,
  });

  final String databasePath;
  final String stagedPath;
  final String rollbackPath;
  final Map<String, dynamic> previousPreferences;
  final String phase;

  static String pathFor(String databasePath) =>
      '$databasePath.restore-journal.json';

  factory RestoreJournal.read({
    required String databasePath,
    required String rollbackPath,
  }) {
    final file = File(pathFor(databasePath));
    final Map<String, dynamic> json;
    try {
      json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    } catch (_) {
      throw const BackupException(
          'restore_interrupted', '恢复日志损坏，请保留应用数据目录并联系开发者');
    }
    if (json['databasePath'] != databasePath ||
        json['stagedPath'] is! String ||
        json['rollbackPath'] is! String ||
        json['previousPreferences'] is! Map ||
        json['phase'] is! String ||
        !knownPhases.contains(json['phase'])) {
      throw const BackupException(
          'restore_interrupted', '恢复日志无效，请保留应用数据目录并联系开发者');
    }
    return RestoreJournal(
      databasePath: databasePath,
      stagedPath: json['stagedPath'] as String,
      rollbackPath: json['rollbackPath'] as String,
      previousPreferences:
          Map<String, dynamic>.from(json['previousPreferences'] as Map),
      phase: json['phase'] as String,
    );
  }

  Future<void> write() => writePhase(phase);

  Future<void> writePhase(String nextPhase) async {
    if (!knownPhases.contains(nextPhase)) {
      throw ArgumentError.value(nextPhase, 'nextPhase', '未知恢复阶段');
    }
    final file = File(pathFor(databasePath));
    final partial = File('${file.path}.tmp');
    await partial.writeAsString(
        jsonEncode({
          'databasePath': databasePath,
          'stagedPath': stagedPath,
          'rollbackPath': rollbackPath,
          'previousPreferences': previousPreferences,
          'phase': nextPhase,
        }),
        flush: true);
    await partial.rename(file.path);
  }

  Future<void> remove() async {
    final file = File(pathFor(databasePath));
    if (await file.exists()) await file.delete();
  }
}
