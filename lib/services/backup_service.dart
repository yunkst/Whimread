import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/database/database_connection.dart';
import '../core/database/database_migrations.dart';
import '../models/llm_provider_config.dart';
import 'backup/backup_archive_codec.dart';
import 'backup/backup_database_snapshot.dart';
import 'backup/backup_models.dart';
import 'backup/backup_preferences_snapshot.dart';
import 'logger_service.dart';
import 'llm_config/provider_key_store.dart';
import 'preferences_service.dart';

export 'backup/backup_archive_codec.dart'
    show
        kBackupFormat,
        kBackupFormatVersion,
        kManifestFileName,
        kDatabaseFileName,
        kPreferencesFileName,
        kBackupFileExtension,
        kBackupExcludedScopes;
export 'backup/backup_models.dart'
    show
        BackupException,
        BackupPackage,
        BackupExportResult,
        BackupRestoreResult;
export 'backup/backup_preferences_snapshot.dart' show kBackupPreferenceKeys;

/// 本地 SQLite + 白名单偏好备份/恢复服务。
///
/// 不读取安全存储，也不备份目录文件；ZIP 中固定只有 manifest、数据库和偏好三部分。
/// 恢复使用同目录暂存 + 整组替换，任何一步失败都会把当前数据库文件组还原。
///
/// 本类保留对外门面，内部职责交由 `lib/services/backup/` 下的协作类：
/// - [BackupArchiveCodec]：ZIP 打包/解包与 manifest 校验；
/// - [BackupPreferencesSnapshot]：白名单偏好读取、校验与恢复；
/// - [BackupDatabaseSnapshot]：SQLite 快照、清理、核心表校验与回滚副本。
class BackupService {
  BackupService({
    DatabaseConnection? connection,
    PreferencesService? preferencesService,
    Future<String> Function()? databasePath,
    Future<Directory> Function()? temporaryDirectory,
    Future<PackageInfo> Function()? packageInfo,
    ProviderKeyStore? providerKeyStore,
  })  : _connection = connection ?? DatabaseConnection(),
        _archiveCodec = const BackupArchiveCodec(
          currentSchemaVersion: DatabaseMigrations.currentVersion,
        ),
        _preferencesSnapshot = BackupPreferencesSnapshot(
          preferencesService ?? PreferencesService.instance,
        ),
        _databaseSnapshot = BackupDatabaseSnapshot(),
        _databasePath = databasePath,
        _temporaryDirectory = temporaryDirectory,
        _packageInfo = packageInfo,
        _providerKeyStore = providerKeyStore;

  final DatabaseConnection _connection;
  final BackupArchiveCodec _archiveCodec;
  final BackupPreferencesSnapshot _preferencesSnapshot;
  final BackupDatabaseSnapshot _databaseSnapshot;
  final Future<String> Function()? _databasePath;
  final Future<Directory> Function()? _temporaryDirectory;
  final Future<PackageInfo> Function()? _packageInfo;
  final ProviderKeyStore? _providerKeyStore;

  static bool _operationInProgress = false;

  /// 生成备份字节，供 file_picker 在 Android/iOS/Web 直接落盘。
  Future<BackupPackage> createBackup() {
    return _exclusive(
      _createBackup,
      failureMessage: '导出备份失败，请检查存储空间后重试',
    );
  }

  /// 将已经生成的备份包写入桌面端 file_picker 返回的路径。
  Future<BackupExportResult> writeBackupPackage(
    BackupPackage package,
    String outputPath,
  ) async {
    File? partial;
    try {
      if (!outputPath.toLowerCase().endsWith('.$kBackupFileExtension')) {
        outputPath = '$outputPath.$kBackupFileExtension';
      }
      final target = File(outputPath);
      await target.parent.create(recursive: true);
      partial =
          File('${target.path}.part-${DateTime.now().microsecondsSinceEpoch}');
      await partial.writeAsBytes(package.bytes, flush: true);
      if (await target.exists()) await target.delete();
      await partial.rename(target.path);
      return BackupExportResult(
        filePath: target.path,
        exportedAt: package.exportedAt,
        includedPreferenceCount: package.includedPreferenceCount,
        byteSize: await target.length(),
      );
    } on FileSystemException catch (e) {
      if (_isInsufficientSpace(e)) {
        throw const BackupException('insufficient_space', '设备存储空间不足，请清理空间后重试');
      }
      throw const BackupException('file_system_error', '写入备份文件失败，请检查目录权限或存储空间');
    } finally {
      try {
        if (partial != null && await partial.exists()) await partial.delete();
      } catch (_) {
        // 不覆盖原始写入错误。
      }
    }
  }

  /// 从 `.whimread` 文件恢复。成功返回回滚副本位置；失败不会留下半套数据库。
  Future<BackupRestoreResult> restoreBackup(String backupFilePath) {
    return _exclusive(
      () => _restoreBackup(backupFilePath),
      failureMessage: '恢复备份失败，请重试或联系开发者',
    );
  }

  Future<T> _exclusive<T>(Future<T> Function() operation,
      {required String failureMessage}) async {
    if (_operationInProgress) {
      throw const BackupException('operation_in_progress', '已有备份或恢复操作正在进行，请稍候');
    }
    _operationInProgress = true;
    try {
      return await operation();
    } on BackupException {
      rethrow;
    } on FileSystemException catch (e) {
      if (_isInsufficientSpace(e)) {
        throw const BackupException('insufficient_space', '设备存储空间不足，请清理空间后重试');
      }
      LoggerService.instance.e(
        '备份文件系统操作失败: ${e.message}',
        category: LogCategory.database,
        tags: ['backup', 'filesystem', 'failed'],
      );
      throw BackupException('file_system_error', failureMessage);
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '备份操作失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['backup', 'failed'],
      );
      throw BackupException('operation_failed', failureMessage);
    } finally {
      _operationInProgress = false;
    }
  }

  Future<BackupPackage> _createBackup() async {
    final work = await _createWorkDirectory(prefix: 'whimread_export_');
    try {
      // VACUUM INTO 由 SQLite 生成一致快照，避免 checkpoint 后其他写事务
      // 修改主库导致复制到混合状态；也不需要为导出长时间锁住数据库。
      final sourcePath = await _resolveDatabasePath();
      final source = File(sourcePath);
      if (!await source.exists()) {
        throw const BackupException('database_missing', '本地数据库不存在，无法导出备份');
      }

      final databaseCopy = File(p.join(work.path, kDatabaseFileName));
      final sourceDb = await _connection.database;
      await _databaseSnapshot.createSnapshot(sourceDb, source, databaseCopy);
      await _databaseSnapshot.sanitizeCopy(databaseCopy);
      await _databaseSnapshot.validateDatabaseFile(
        databaseCopy,
        expectedSchemaVersion: DatabaseMigrations.currentVersion,
      );

      final preferences = await _preferencesSnapshot.readWhitelist();
      final packageInfo =
          await (_packageInfo?.call() ?? PackageInfo.fromPlatform());
      final exportedAt = DateTime.now().toUtc();

      return _archiveCodec.encode(
        databaseBytes: await databaseCopy.readAsBytes(),
        preferences: preferences,
        appVersion: packageInfo.version,
        exportedAt: exportedAt,
      );
    } finally {
      await _deleteDirectory(work);
    }
  }

  Future<BackupRestoreResult> _restoreBackup(String backupFilePath) async {
    final input = File(backupFilePath);
    if (!await input.exists()) {
      throw const BackupException('backup_missing', '未找到所选备份文件，请重新选择');
    }
    if (await input.length() > BackupArchiveCodec.maxArchiveBytes) {
      throw const BackupException('backup_too_large', '备份文件超过 512 MB，无法恢复');
    }

    final BackupArchivePayload payload;
    try {
      payload = _archiveCodec.decodeAndValidate(await input.readAsBytes());
    } on BackupException {
      rethrow;
    } catch (_) {
      throw const BackupException('corrupt_backup', '备份文件损坏或格式不正确，请重新选择完整的备份');
    }

    final work = await _createWorkDirectory(
      prefix: 'whimread_restore_',
      databaseParent: true,
    );
    Directory? rollbackDirectory;
    var replacementStarted = false;
    try {
      final stagedDatabase = File(p.join(work.path, kDatabaseFileName));
      await stagedDatabase.writeAsBytes(payload.databaseBytes, flush: true);
      await _databaseSnapshot.validateDatabaseFile(
        stagedDatabase,
        expectedSchemaVersion: payload.schemaVersion,
      );
      // 即使是外部制作的备份，也不允许明文 API Key 随数据库进入本机。
      await _databaseSnapshot.sanitizeCopy(stagedDatabase);

      final currentPreferences = await _preferencesSnapshot.readWhitelist(
        includeLegacyRestoreKeys: true,
      );
      final oldProviderIds = await _prepareProviderKeysForRestore();
      await _connection.checkpointWal();
      await _connection.close();

      final databasePath = await _resolveDatabasePath();
      rollbackDirectory = await _databaseSnapshot.createRollbackDirectory(
        databasePath: databasePath,
      );
      await _databaseSnapshot.copyDatabaseFilesTo(
        rollbackDirectory,
        databasePath: databasePath,
      );
      final journal = RestoreJournal(
        databasePath: databasePath,
        stagedPath: stagedDatabase.path,
        rollbackPath: rollbackDirectory.path,
        previousPreferences: currentPreferences,
        phase: 'prepared',
      );
      await journal.write();
      await journal.writePhase('installing');

      // 保留主库直到暂存库已经验证完毕，再用同目录 rename 替换。主库路径
      // 不会出现“旧库已移走、新库尚未落盘”的空窗，进程中断也可由日志恢复。
      for (final suffix in const ['-wal', '-shm']) {
        final current = File('${journal.databasePath}$suffix');
        if (await current.exists()) await current.delete();
      }
      replacementStarted = true;
      await stagedDatabase.rename(journal.databasePath);
      await journal.writePhase('installed');

      try {
        await _connection.reopen(
          databasePath: journal.databasePath,
          allowRestoreJournal: true,
        );
        await _databaseSnapshot.verifyReopenedDatabase(
          await _connection.database,
        );
        await _removeOrphanProviderKeys(oldProviderIds);
      } catch (_) {
        await _rollbackRestore(journal, replacementStarted);
        replacementStarted = false;
        await _connection.reopen(databasePath: journal.databasePath);
        throw const BackupException(
            'restore_failed', '恢复后的数据库无法读取，已自动回滚到恢复前数据');
      }

      try {
        await _preferencesSnapshot.apply(payload.preferences);
      } catch (_) {
        await _rollbackRestore(journal, replacementStarted);
        replacementStarted = false;
        await _connection.reopen(databasePath: journal.databasePath);
        throw const BackupException('restore_failed', '恢复偏好设置失败，已自动回滚到恢复前数据');
      }

      await journal.remove();
      return BackupRestoreResult(
        rollbackPath: rollbackDirectory.path,
        restoredPreferenceCount: payload.preferences.length,
      );
    } on BackupException {
      rethrow;
    } on FileSystemException catch (e) {
      if (_isInsufficientSpace(e)) {
        throw const BackupException('insufficient_space', '设备存储空间不足，请清理空间后重试');
      }
      if (replacementStarted && rollbackDirectory != null) {
        final journal = RestoreJournal.read(
          databasePath: await _resolveDatabasePath(),
          rollbackPath: rollbackDirectory.path,
        );
        await _rollbackRestore(journal, true);
        replacementStarted = false;
        await _connection.reopen(databasePath: journal.databasePath);
      }
      throw const BackupException('restore_failed', '恢复备份失败，已保留恢复前数据库副本');
    } catch (_) {
      if (replacementStarted && rollbackDirectory != null) {
        final journal = RestoreJournal.read(
          databasePath: await _resolveDatabasePath(),
          rollbackPath: rollbackDirectory.path,
        );
        await _rollbackRestore(journal, true);
        replacementStarted = false;
        await _connection.reopen(databasePath: journal.databasePath);
      }
      throw const BackupException('corrupt_backup', '备份文件损坏，无法恢复；当前数据未被替换');
    } finally {
      await _deleteDirectory(work);
      // 若在移动文件前失败，确保当前连接仍可用。
      if (!replacementStarted && rollbackDirectory == null) {
        try {
          if (!_connection.isInitialized) {
            await _connection.reopen(
                databasePath: await _resolveDatabasePath());
          }
        } catch (_) {
          // 原始异常更有价值，由调用方决定是否提示用户重启。
        }
      }
    }
  }

  Future<Set<int>> _prepareProviderKeysForRestore() async {
    final keyStore = _providerKeyStore;
    if (keyStore == null) return const <int>{};
    if (keyStore is! ProviderKeyBindingStore) {
      throw const BackupException(
        'provider_key_unavailable',
        '当前安全存储不支持 endpoint 绑定，已取消恢复以保护凭据安全',
      );
    }
    final bindingStore = keyStore as ProviderKeyBindingStore;
    try {
      final db = await _connection.database;
      final rows = await db.query(
        'llm_configs',
        columns: ['id', 'api_url'],
      );
      final ids = <int>{};
      for (final row in rows) {
        final id = row['id'] as int;
        ids.add(id);
        final key = await bindingStore.readStrict(id);
        if (key == null || key.isEmpty) continue;
        final binding = await bindingStore.readEndpointBinding(id);
        if (binding == null) {
          await bindingStore.writeEndpointBinding(
            id,
            LlmProviderConfig.normalizeApiUrl('${row['api_url']}'),
          );
        }
      }
      return ids;
    } catch (e) {
      LoggerService.instance.e(
        '恢复前读取供应商 Key 绑定失败: $e',
        category: LogCategory.database,
        tags: ['backup', 'provider_key', 'prepare_failed'],
      );
      throw const BackupException(
        'provider_key_unavailable',
        '无法验证本机供应商 Key 绑定，已取消恢复以保护凭据安全',
      );
    }
  }

  Future<void> _removeOrphanProviderKeys(Set<int> oldProviderIds) async {
    final keyStore = _providerKeyStore;
    if (keyStore == null) return;
    try {
      final db = await _connection.database;
      final rows = await db.query('llm_configs', columns: ['id']);
      for (final row in rows) {
        final id = row['id'] as int;
        if (!oldProviderIds.contains(id)) {
          await keyStore.delete(id);
        }
      }
    } catch (e) {
      // 孤儿 Key 没有对应旧配置；即使清理失败，endpoint binding 仍会阻止误用。
      LoggerService.instance.w(
        '清理恢复后的孤儿供应商 Key 失败: $e',
        category: LogCategory.database,
        tags: ['backup', 'provider_key', 'orphan_cleanup_failed'],
      );
    }
  }

  Future<void> _rollbackRestore(
    RestoreJournal journal,
    bool replacementStarted,
  ) async {
    await _connection.close();
    if (!replacementStarted) return;
    await _databaseSnapshot.restoreDatabaseFilesFromRollback(journal);
    // 偏好也必须恢复成功后才清除日志；失败时留给下次启动继续重试。
    await _preferencesSnapshot.apply(journal.previousPreferences);
    await journal.remove();
  }

  /// 应用启动时完成上次恢复中断的回滚。任何未完成日志存在时都不允许把
  /// 缺失/半套数据库当成新库打开；恢复失败会保留日志并阻止空库创建。
  Future<bool> recoverInterruptedRestore() async {
    final dbPath = await _resolveDatabasePath();
    final journalFile = File(RestoreJournal.pathFor(dbPath));
    if (!await journalFile.exists()) return false;

    final journal = RestoreJournal.read(
      databasePath: dbPath,
      rollbackPath: p.join(p.dirname(dbPath), 'backup_rollbacks'),
    );
    final stagedExists = await File(journal.stagedPath).exists();
    final bool needsRollback;
    switch (journal.phase) {
      case 'installed':
        needsRollback = true;
        break;
      case 'installing':
        needsRollback = !stagedExists;
        break;
      case 'prepared':
        needsRollback = false;
        break;
      default:
        // read 已做严格校验；这里再次 fail-closed，防止未来新增 phase 时误删日志。
        throw const BackupException(
          'restore_interrupted',
          '检测到未知恢复阶段，已保留日志并阻止打开数据库',
        );
    }
    if (!needsRollback) {
      // prepared 尚未改动当前库；installing 且暂存库仍存在，说明 rename
      // 没有发生，当前主库仍是 checkpoint 后的旧库。
      await journal.remove();
      return false;
    }

    await _connection.close();
    await _databaseSnapshot.restoreDatabaseFilesFromRollback(journal);
    await _preferencesSnapshot.apply(journal.previousPreferences);
    await journal.remove();
    return true;
  }

  Future<String> _resolveDatabasePath() async {
    final pathProvider = _databasePath;
    if (pathProvider != null) return pathProvider();
    return _connection.databasePath;
  }

  Future<Directory> _createWorkDirectory({
    required String prefix,
    bool databaseParent = false,
  }) async {
    final Directory base;
    if (databaseParent) {
      base = Directory(p.dirname(await _resolveDatabasePath()));
    } else {
      base = await (_temporaryDirectory?.call() ?? getTemporaryDirectory());
    }
    await base.create(recursive: true);
    return Directory(p.join(
            base.path, '${prefix}_${DateTime.now().microsecondsSinceEpoch}'))
        .create(recursive: true);
  }

  bool _isInsufficientSpace(FileSystemException error) {
    final code = error.osError?.errorCode;
    final text =
        '${error.message} ${error.osError?.message ?? ''}'.toLowerCase();
    return code == 28 ||
        code == 39 ||
        code == 112 ||
        text.contains('no space') ||
        text.contains('disk full') ||
        text.contains('空间不足');
  }

  Future<void> _deleteDirectory(Directory directory) async {
    try {
      if (await directory.exists()) await directory.delete(recursive: true);
    } catch (_) {
      // 清理失败不能覆盖真正的备份/恢复结果。
    }
  }
}
