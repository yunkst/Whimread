import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/database/database_connection.dart';
import 'package:novel_app/core/database/database_migrations.dart';
import 'package:novel_app/models/reader_display_settings.dart';
import 'package:novel_app/models/reader_preferences.dart';
import 'package:novel_app/repositories/llm_config_repository.dart';
import 'package:novel_app/services/backup_service.dart';
import 'package:novel_app/services/llm_config/provider_key_store.dart';
import 'package:novel_app/services/preferences_service.dart';
import 'package:novel_app/services/reader_settings_service.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../../helpers/test_database_setup.dart';

class _MemoryBackupKeyStore
    implements ProviderKeyStore, ProviderKeyBindingStore {
  final Map<int, String> keys = {};
  final Map<int, String> bindings = {};

  @override
  Future<String?> read(int id) async => keys[id];

  @override
  Future<String?> readStrict(int id) async => keys[id];

  @override
  Future<String?> readEndpointBinding(int id) async => bindings[id];

  @override
  Future<void> writeEndpointBinding(int id, String endpoint) async {
    bindings[id] = endpoint;
  }

  @override
  Future<void> deleteEndpointBinding(int id) async {
    bindings.remove(id);
  }

  @override
  Future<void> write(int id, String apiKey) async {
    keys[id] = apiKey;
  }

  @override
  Future<void> delete(int id) async {
    keys.remove(id);
    bindings.remove(id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory sandbox;
  late String dbPath;
  late Database db;
  late BackupService service;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('whimread_backup_test_');
    dbPath = p.join(sandbox.path, 'novel_reader.db');
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: '随心阅读',
      packageName: 'com.example.novel_app',
      version: '3.4.0',
      buildNumber: '177',
      buildSignature: '',
    );
    TestDatabaseSetup.init();
    db = await openDatabase(
      dbPath,
      version: DatabaseMigrations.currentVersion,
      onConfigure: (database) async {
        await database.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (database, version) async {
        await DatabaseMigrations.createV1Tables(database);
        await DatabaseMigrations.upgrade(database, 1, version);
      },
    );
    DatabaseConnection.forTesting(db);
    service = BackupService(
      connection: DatabaseConnection(),
      preferencesService: PreferencesService.instance,
      databasePath: () async => dbPath,
      temporaryDirectory: () async => sandbox,
    );
  });

  tearDown(() async {
    await DatabaseConnection.resetInstance();
    await db.close();
    if (await sandbox.exists()) await sandbox.delete(recursive: true);
  });

  test('导出只包含三个文件，且 API Key 与敏感偏好不进入备份', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('llm_api_key_1', 'sk-preference-secret');
    await prefs.setString('flutter.logs', 'log-secret');
    await prefs.setDouble('reader_font_size', 23.5);
    await prefs.setString(
      ReaderSettingsService.preferencesKey,
      jsonEncode(const ReaderPreferences(
        display: ReaderDisplaySettings(fontSize: 23.5),
        scrollSpeed: 2.0,
      ).toJson()),
    );
    await prefs.setString(
      'reader_settings_per_novel',
      jsonEncode({
        'https://example.com/legacy': {'fontSize': 28}
      }),
    );
    await db.insert('llm_configs', {
      'name': '测试供应商',
      'api_url': 'https://example.com',
      'api_key': 'sk-database-secret',
      'model': 'test-model',
      'created_at': 1,
      'updated_at': 1,
    });

    final output = p.join(sandbox.path, 'backup.whimread');
    final package = await service.createBackup();
    expect(package.bytes.take(2), [0x50, 0x4b]);
    final result = await service.writeBackupPackage(package, output);

    expect(await File(output).exists(), isTrue);
    expect(result.includedPreferenceCount, 2);
    final archive = ZipDecoder().decodeBytes(await File(output).readAsBytes());
    expect(
      archive.map((e) => e.name).toSet(),
      {'manifest.json', 'database.sqlite', 'preferences.json'},
    );

    final preferencesText =
        utf8.decode(archive.findFile('preferences.json')!.content as List<int>);
    final databaseText = latin1
        .decode(archive.findFile('database.sqlite')!.content as List<int>);
    expect(preferencesText, contains('reader_preferences_v2'));
    expect(preferencesText, contains('reader_font_size'));
    expect(preferencesText, isNot(contains('reader_settings_per_novel')));
    expect(preferencesText, isNot(contains('llm_api_key_1')));
    expect(preferencesText, isNot(contains('sk-preference-secret')));
    expect(preferencesText, isNot(contains('log-secret')));
    expect(databaseText, isNot(contains('sk-database-secret')));

    // 源数据库仍保留原值，清理只发生在备份副本。
    final sourceRows = await db.query('llm_configs', columns: ['api_key']);
    expect(sourceRows.single['api_key'], 'sk-database-secret');
  });

  test('损坏备份被拒绝且当前数据库保持不变', () async {
    await db.insert('bookshelf', {
      'title': '当前小说',
      'author': '作者',
      'url': 'https://example.com/current',
      'addedAt': 1,
    });
    final corrupt = File(p.join(sandbox.path, 'corrupt.whimread'));
    await corrupt.writeAsBytes(utf8.encode('not a zip file'));

    await expectLater(
      service.restoreBackup(corrupt.path),
      throwsA(isA<BackupException>()
          .having((e) => e.code, 'code', 'corrupt_backup')
          .having((e) => e.message, 'message', contains('损坏'))),
    );
    final rows = await db.query('bookshelf', columns: ['title']);
    expect(rows.single['title'], '当前小说');
  });

  test('高于当前数据库版本的备份被拒绝', () async {
    final databaseBytes = await File(dbPath).readAsBytes();
    final archive = Archive()
      ..addFile(ArchiveFile.string(
          'manifest.json',
          jsonEncode({
            'format': kBackupFormat,
            'formatVersion': kBackupFormatVersion,
            'appVersion': '99.0.0',
            'dbSchemaVersion': DatabaseMigrations.currentVersion + 1,
            'exportedAt': DateTime.now().toUtc().toIso8601String(),
            'included': {
              'database': true,
              'databaseFile': kDatabaseFileName,
              'preferencesFile': kPreferencesFileName,
              'preferenceKeys': <String>[],
            },
            'excluded': kBackupExcludedScopes,
          })))
      ..addFile(ArchiveFile.string('preferences.json', '{}'))
      ..addFile(
          ArchiveFile(kDatabaseFileName, databaseBytes.length, databaseBytes));
    final file = File(p.join(sandbox.path, 'future.whimread'));
    await file.writeAsBytes(ZipEncoder().encode(archive)!);

    await expectLater(
      service.restoreBackup(file.path),
      throwsA(isA<BackupException>()
          .having((e) => e.code, 'code', 'database_too_new')
          .having((e) => e.message, 'message', contains('升级应用'))),
    );
  });

  test('恢复后数据可读、偏好恢复且回滚副本存在', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('reader_font_size', 20);
    await db.insert('bookshelf', {
      'title': '备份时小说',
      'author': '作者',
      'url': 'https://example.com/backup',
      'addedAt': 1,
    });
    final backup = p.join(sandbox.path, 'roundtrip.whimread');
    final package = await service.createBackup();
    await service.writeBackupPackage(package, backup);
    final exportedArchive =
        ZipDecoder().decodeBytes(await File(backup).readAsBytes());
    final exportedDatabase =
        File(p.join(sandbox.path, 'exported-check.sqlite'));
    await exportedDatabase.writeAsBytes(
        exportedArchive.findFile(kDatabaseFileName)!.content as List<int>);
    final exportedDb = await openDatabase(exportedDatabase.path,
        readOnly: true, singleInstance: false);
    expect(await exportedDb.query('bookshelf'), hasLength(1));
    await exportedDb.close();

    await db.update('bookshelf', {'title': '恢复前小说'},
        where: 'url = ?', whereArgs: ['https://example.com/backup']);
    await prefs.setDouble('reader_font_size', 30);

    final result = await service.restoreBackup(backup);
    db = await DatabaseConnection().database;
    final diskDb =
        await openDatabase(dbPath, readOnly: true, singleInstance: false);
    expect(await diskDb.query('bookshelf'), hasLength(1));
    await diskDb.close();

    final restoredRows = await db.query('bookshelf', columns: ['title']);
    expect(restoredRows.single['title'], '备份时小说');
    expect(prefs.getDouble('reader_font_size'), 20);
    expect(await Directory(result.rollbackPath).exists(), isTrue);
    final rollbackFile = File(p.join(result.rollbackPath, 'novel_reader.db'));
    expect(await rollbackFile.exists(), isTrue);

    final rollbackDb = await openDatabase(
      rollbackFile.path,
      readOnly: true,
      singleInstance: false,
    );
    try {
      final rollbackRows =
          await rollbackDb.query('bookshelf', columns: ['title']);
      expect(rollbackRows.single['title'], '恢复前小说');
    } finally {
      await rollbackDb.close();
    }
  });

  test('恢复旧备份应接受按书键并由阅读设置迁移清理', () async {
    final databaseBytes = await File(dbPath).readAsBytes();
    const legacyPerNovel =
        '{"https://example.com/old":{"fontSize":22,"pageMode":"none"}}';
    final manifest = {
      'format': kBackupFormat,
      'formatVersion': kBackupFormatVersion,
      'appVersion': '3.4.0',
      'dbSchemaVersion': DatabaseMigrations.currentVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'included': {
        'database': true,
        'databaseFile': kDatabaseFileName,
        'preferencesFile': kPreferencesFileName,
        'preferenceKeys': ['reader_settings_per_novel'],
      },
      'excluded': kBackupExcludedScopes,
    };
    final archive = Archive()
      ..addFile(ArchiveFile.string(kManifestFileName, jsonEncode(manifest)))
      ..addFile(ArchiveFile.string(
        kPreferencesFileName,
        jsonEncode({'reader_settings_per_novel': legacyPerNovel}),
      ))
      ..addFile(
          ArchiveFile(kDatabaseFileName, databaseBytes.length, databaseBytes));
    final file = File(p.join(sandbox.path, 'legacy.whimread'));
    await file.writeAsBytes(ZipEncoder().encode(archive)!);

    await service.restoreBackup(file.path);
    db = await DatabaseConnection().database;
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('reader_settings_per_novel'), legacyPerNovel);

    final migrated = await ReaderSettingsService.instance.getPreferences();
    expect(migrated.display.fontSize, 22);
    expect(migrated.display.pageTurnAnimation.name, 'none');
    expect(prefs.containsKey('reader_settings_per_novel'), isFalse);
    expect(prefs.containsKey(ReaderSettingsService.preferencesKey), isTrue);
  });

  test('拒绝类型错误的合法偏好键', () async {
    final backup = p.join(sandbox.path, 'valid.whimread');
    final package = await service.createBackup();
    await service.writeBackupPackage(package, backup);
    final archive = ZipDecoder().decodeBytes(await File(backup).readAsBytes());
    final manifest = Map<String, dynamic>.from(jsonDecode(utf8
        .decode(archive.findFile(kManifestFileName)!.content as List<int>)));
    (manifest['included'] as Map<String, dynamic>)['preferenceKeys'] = [
      'reader_font_size'
    ];
    final invalid = Archive()
      ..addFile(ArchiveFile.string(kManifestFileName, jsonEncode(manifest)))
      ..addFile(ArchiveFile.string(
          kPreferencesFileName, jsonEncode({'reader_font_size': '20'})))
      ..addFile(archive.findFile(kDatabaseFileName)!);
    final file = File(p.join(sandbox.path, 'wrong-type.whimread'));
    await file.writeAsBytes(ZipEncoder().encode(invalid)!);

    await expectLater(
      service.restoreBackup(file.path),
      throwsA(isA<BackupException>()
          .having((e) => e.code, 'code', 'invalid_preferences')),
    );
  });

  test('启动回滚未完成的恢复并还原旧偏好', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('reader_font_size', 20);
    await db.insert('bookshelf', {
      'title': '中断前小说',
      'author': '作者',
      'url': 'https://example.com/old',
      'addedAt': 1,
    });
    final rollback = p.join(sandbox.path, 'backup_rollbacks', 'rollback_test');
    await Directory(rollback).create(recursive: true);
    await db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    await db.close();
    await File(dbPath).copy(p.join(rollback, 'novel_reader.db'));
    final savedDb = await openDatabase(p.join(rollback, 'novel_reader.db'),
        readOnly: true, singleInstance: false);
    expect(await savedDb.query('bookshelf', columns: ['title']), [
      {'title': '中断前小说'}
    ]);
    await savedDb.close();

    db = await openDatabase(dbPath, singleInstance: false);
    await db.update('bookshelf', {'title': '未完成的新数据'});
    await db.close();
    await prefs.setDouble('reader_font_size', 30);
    final journalData = <String, dynamic>{
      'databasePath': dbPath,
      'stagedPath': p.join(sandbox.path, 'missing-staged.db'),
      'rollbackPath': rollback,
      'previousPreferences': {'reader_font_size': 20.0},
      'phase': 'installed',
    };
    final journalFile = File('$dbPath.restore-journal.json');
    await journalFile.writeAsString(jsonEncode(journalData), flush: true);

    expect(await service.recoverInterruptedRestore(), isTrue);
    expect(await File('$dbPath.restore-journal.json').exists(), isFalse);
    final recoveredDisk =
        await openDatabase(dbPath, readOnly: true, singleInstance: false);
    expect(await recoveredDisk.query('bookshelf', columns: ['title']), [
      {'title': '中断前小说'}
    ]);
    await recoveredDisk.close();
    await DatabaseConnection().reopen(databasePath: dbPath);
    db = await DatabaseConnection().database;
    final rows = await db.query('bookshelf', columns: ['title']);
    expect(rows.single['title'], '中断前小说');
    expect(prefs.getDouble('reader_font_size'), 20);

    // 模拟“数据库已回滚、journal 尚未删除”的二次中断：副本仍可用，
    // 重复恢复不能再次消耗唯一回滚文件或删除当前主库。
    expect(await File(p.join(rollback, 'novel_reader.db')).exists(), isTrue);
    await journalFile.writeAsString(jsonEncode(journalData), flush: true);
    expect(await service.recoverInterruptedRestore(), isTrue);
    expect(await File(p.join(rollback, 'novel_reader.db')).exists(), isTrue);
    await DatabaseConnection().reopen(databasePath: dbPath);
    db = await DatabaseConnection().database;
    expect((await db.query('bookshelf', columns: ['title'])).single['title'],
        '中断前小说');
  });

  test('恢复备份后本机 Key 不会绑定到备份中的新 endpoint', () async {
    final keyStore = _MemoryBackupKeyStore();
    final secureService = BackupService(
      connection: DatabaseConnection(),
      preferencesService: PreferencesService.instance,
      databasePath: () async => dbPath,
      temporaryDirectory: () async => sandbox,
      providerKeyStore: keyStore,
    );
    const oldEndpoint = 'https://old.example.com/v1';
    const newEndpoint = 'https://new.example.com/v1';
    await db.insert('llm_configs', {
      'name': 'BackupProvider',
      'api_url': oldEndpoint,
      'api_key': '',
      'model': 'model',
      'is_default': 1,
      'sort_order': 0,
      'created_at': 1,
      'updated_at': 1,
    });
    await keyStore.write(1, 'sk-old-device');
    await keyStore.writeEndpointBinding(1, oldEndpoint);

    final backup = File(p.join(sandbox.path, 'provider.whimread'));
    final package = await secureService.createBackup();
    await secureService.writeBackupPackage(package, backup.path);

    await db.update(
      'llm_configs',
      {'api_url': newEndpoint},
      where: 'id = ?',
      whereArgs: [1],
    );
    await keyStore.write(1, 'sk-new-device');
    await keyStore.writeEndpointBinding(1, newEndpoint);

    await secureService.restoreBackup(backup.path);

    final repo = LlmConfigRepository(
      dbConnection: DatabaseConnection(),
      keyStore: keyStore,
    );
    final restored = await repo.getById(1);
    expect(restored?.apiUrl, oldEndpoint);
    expect(restored?.apiKey, isEmpty, reason: '绑定不匹配时禁止把本机 Key 发往备份 endpoint');
  });

  test('恢复前校验偏好白名单，拒绝夹带 API Key 的备份', () async {
    final databaseBytes = await File(dbPath).readAsBytes();
    final manifest = {
      'format': kBackupFormat,
      'formatVersion': kBackupFormatVersion,
      'appVersion': '3.4.0',
      'dbSchemaVersion': DatabaseMigrations.currentVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'included': {
        'database': true,
        'databaseFile': kDatabaseFileName,
        'preferencesFile': kPreferencesFileName,
        'preferenceKeys': ['llm_api_key_1'],
      },
      'excluded': kBackupExcludedScopes,
    };
    final archive = Archive()
      ..addFile(ArchiveFile.string('manifest.json', jsonEncode(manifest)))
      ..addFile(ArchiveFile.string(
          'preferences.json', jsonEncode({'llm_api_key_1': 'secret'})))
      ..addFile(
          ArchiveFile(kDatabaseFileName, databaseBytes.length, databaseBytes));
    final file = File(p.join(sandbox.path, 'unsafe.whimread'));
    await file.writeAsBytes(ZipEncoder().encode(archive)!);

    await expectLater(
      service.restoreBackup(file.path),
      throwsA(isA<BackupException>()
          .having((e) => e.code, 'code', 'invalid_preferences')),
    );
  });
}
