import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/services/backup/backup_database_snapshot.dart';
import 'package:novel_app/services/backup/backup_models.dart';
import 'package:sqflite/sqflite.dart';

class _SnapshotDatabase implements Database {
  _SnapshotDatabase(this.version, this.busy);
  final String version;
  final int busy;
  final statements = <String>[];

  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql,
      [List<Object?>? args]) async {
    statements.add(sql);
    if (sql.contains('sqlite_version')) {
      return [
        {'version': version}
      ];
    }
    if (sql.contains('wal_checkpoint')) {
      return [
        {'busy': busy}
      ];
    }
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('SQLite < 3.27 checkpoint busy 时抛 database_busy 且不复制', () async {
    final dir = await Directory.systemTemp.createTemp('backup_busy_');
    addTearDown(() => dir.delete(recursive: true));
    final source = File('${dir.path}/source.db');
    final destination = File('${dir.path}/copy.db');
    await source.writeAsBytes([1, 2, 3]);
    final db = _SnapshotDatabase('3.26.0', 1);

    await expectLater(
      BackupDatabaseSnapshot().createSnapshot(db, source, destination),
      throwsA(isA<BackupException>()
          .having((e) => e.code, 'code', 'database_busy')
          .having((e) => e.message, 'message', contains('正忙'))),
    );
    expect(await destination.exists(), isFalse);
    expect(db.statements, [
      'SELECT sqlite_version() AS version',
      'PRAGMA wal_checkpoint(TRUNCATE)',
    ]);
  });

  test('SQLite < 3.27 checkpoint 成功后复制主库', () async {
    final dir = await Directory.systemTemp.createTemp('backup_copy_');
    addTearDown(() => dir.delete(recursive: true));
    final source = File('${dir.path}/source.db');
    final destination = File('${dir.path}/copy.db');
    await source.writeAsBytes([1, 2, 3]);

    await BackupDatabaseSnapshot()
        .createSnapshot(_SnapshotDatabase('3.26.0', 0), source, destination);

    expect(await destination.readAsBytes(), [1, 2, 3]);
  });

  test('RestoreJournal 未知 phase fail-closed，不删除日志', () async {
    final dir = await Directory.systemTemp.createTemp('restore_phase_');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/novel_reader.db';
    final journalFile = File(RestoreJournal.pathFor(path));
    await journalFile.writeAsString(jsonEncode({
      'databasePath': path,
      'stagedPath': '${dir.path}/staged.db',
      'rollbackPath': '${dir.path}/rollback',
      'previousPreferences': <String, dynamic>{},
      'phase': 'unknown_future_phase',
    }));

    expect(
      () => RestoreJournal.read(
          databasePath: path, rollbackPath: '${dir.path}/rollback'),
      throwsA(isA<BackupException>()
          .having((e) => e.code, 'code', 'restore_interrupted')),
    );
    expect(await journalFile.exists(), isTrue);
  });
}
