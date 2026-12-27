import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' hide ZLibDecoder;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../core/database/database_connection.dart';
import '../core/database/database_migrations.dart';
import 'logger_service.dart';
import 'preferences_service.dart';

/// 本地备份文件格式标识。
const String kBackupFormat = 'whimread-backup';

/// 当前备份格式版本。只有相同的格式版本可以恢复。
const int kBackupFormatVersion = 1;

const String kManifestFileName = 'manifest.json';
const String kDatabaseFileName = 'database.sqlite';
const String kPreferencesFileName = 'preferences.json';
const String kBackupFileExtension = 'whimread';

/// 明确的白名单偏好。未列出的键（API Key、日志、缓存、安全存储等）绝不进入备份。
///
/// 这是安全边界而不是「尽量多备份」：新增偏好时必须逐项评估后再加入。
const Set<String> kBackupPreferenceKeys = {
  // 阅读设置（全局默认与按书记忆）
  'reader_font_size',
  'reader_scroll_speed',
  'reader_text_brightness',
  'reader_line_height',
  'reader_letter_spacing',
  'reader_page_margin',
  'reader_font_family',
  'reader_align',
  'reader_bold',
  'reader_indent',
  'reader_page_mode',
  'reader_background',
  'reader_settings_per_novel',
  // 主题与新手引导
  'theme_mode',
  'onboarding_completed',
  // 浏览器设置、收藏与找书偏好
  'browser_desktop_mode',
  'browser_bookmarks',
  'browser_bookmark_groups',
  'find_book_sites_json',
  'find_book_recent_json',
  // 书架与轻量 UI 偏好
  'current_bookshelf_kind',
  'current_bookshelf_id',
  'text_game.gm_thinking_visible',
  // 应用更新偏好
  'app_update_ignore_version',
  'app_update_preview_channel',
};

enum _PreferenceKind {
  boolean,
  integer,
  double,
  string,
  stringList,
  jsonMap,
  jsonList
}

/// 每个白名单键的精确类型。仅校验“是基础类型”会让合法键携带错误类型，
/// 恢复成功后才在阅读设置等 Provider 中崩溃。
const Map<String, _PreferenceKind> _backupPreferenceTypes = {
  'reader_font_size': _PreferenceKind.double,
  'reader_scroll_speed': _PreferenceKind.double,
  'reader_text_brightness': _PreferenceKind.double,
  'reader_line_height': _PreferenceKind.double,
  'reader_letter_spacing': _PreferenceKind.double,
  'reader_page_margin': _PreferenceKind.double,
  'reader_font_family': _PreferenceKind.string,
  'reader_align': _PreferenceKind.string,
  'reader_bold': _PreferenceKind.boolean,
  'reader_indent': _PreferenceKind.boolean,
  'reader_page_mode': _PreferenceKind.string,
  'reader_background': _PreferenceKind.string,
  'reader_settings_per_novel': _PreferenceKind.jsonMap,
  'theme_mode': _PreferenceKind.string,
  'onboarding_completed': _PreferenceKind.boolean,
  'browser_desktop_mode': _PreferenceKind.boolean,
  'browser_bookmarks': _PreferenceKind.stringList,
  'browser_bookmark_groups': _PreferenceKind.stringList,
  'find_book_sites_json': _PreferenceKind.jsonList,
  'find_book_recent_json': _PreferenceKind.jsonList,
  'current_bookshelf_kind': _PreferenceKind.string,
  'current_bookshelf_id': _PreferenceKind.integer,
  'text_game.gm_thinking_visible': _PreferenceKind.boolean,
  'app_update_ignore_version': _PreferenceKind.string,
  'app_update_preview_channel': _PreferenceKind.boolean,
};

/// 备份包明确声明排除的范围，同时用于恢复时的结构校验。
const List<String> kBackupExcludedScopes = [
  'api_keys',
  'secure_storage',
  'logs',
  'cache',
  'media_files',
  'non_whitelisted_preferences',
];

const Set<String> _sqliteFileSuffixes = {'', '-wal', '-shm'};
const int _maxArchiveBytes = 512 * 1024 * 1024;
const int _maxUncompressedBytes = 1024 * 1024 * 1024;

/// 可向用户展示的备份错误。[code] 供 UI/测试分类，[message] 始终为中文。
class BackupException implements Exception {
  const BackupException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// 已生成但尚未写入用户所选位置的备份包。
///
/// Android/iOS 的 file_picker 要求在打开保存面板时提供 bytes；桌面端则用
/// [BackupService.writeBackupPackage] 将同一份 bytes 写到返回路径。
class BackupPackage {
  const BackupPackage({
    required this.bytes,
    required this.exportedAt,
    required this.includedPreferenceCount,
  });

  final Uint8List bytes;
  final DateTime exportedAt;
  final int includedPreferenceCount;
}

/// 导出结果。
class BackupExportResult {
  const BackupExportResult({
    required this.filePath,
    required this.exportedAt,
    required this.includedPreferenceCount,
    required this.byteSize,
  });

  final String filePath;
  final DateTime exportedAt;
  final int includedPreferenceCount;
  final int byteSize;
}

/// 恢复结果。[rollbackPath] 指向自动保留的恢复前数据库副本。
class BackupRestoreResult {
  const BackupRestoreResult({
    required this.rollbackPath,
    required this.restoredPreferenceCount,
  });

  final String rollbackPath;
  final int restoredPreferenceCount;
}

/// 本地 SQLite + 白名单偏好备份/恢复服务。
///
/// 不读取安全存储，也不备份目录文件；ZIP 中固定只有 manifest、数据库和偏好三部分。
/// 恢复使用同目录暂存 + 整组替换，任何一步失败都会把当前数据库文件组还原。
class BackupService {
  BackupService({
    DatabaseConnection? connection,
    PreferencesService? preferencesService,
    Future<String> Function()? databasePath,
    Future<Directory> Function()? temporaryDirectory,
    Future<PackageInfo> Function()? packageInfo,
  })  : _connection = connection ?? DatabaseConnection(),
        _preferencesService = preferencesService ?? PreferencesService.instance,
        _databasePath = databasePath,
        _temporaryDirectory = temporaryDirectory,
        _packageInfo = packageInfo;

  final DatabaseConnection _connection;
  final PreferencesService _preferencesService;
  final Future<String> Function()? _databasePath;
  final Future<Directory> Function()? _temporaryDirectory;
  final Future<PackageInfo> Function()? _packageInfo;

  static bool _operationInProgress = false;

  /// 生成备份字节，供 file_picker 在 Android/iOS/Web 直接落盘。
  Future<BackupPackage> createBackup() {
    return _exclusive(
      _createBackup,
      failureMessage: '导出备份失败，请检查存储空间后重试',
    );
  }

  /// 导出 `.whimread` 备份。[outputPath] 由现有 file_picker 的保存流程提供。
  Future<BackupExportResult> exportBackup(String outputPath) {
    return _exclusive(
      () => _exportBackup(outputPath),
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

  Future<BackupExportResult> _exportBackup(String outputPath) async {
    final package = await _createBackup();
    return writeBackupPackage(package, outputPath);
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
      await _createDatabaseSnapshot(sourceDb, source, databaseCopy);
      await _sanitizeDatabaseCopy(databaseCopy);
      await _validateDatabaseFile(
        databaseCopy,
        expectedSchemaVersion: DatabaseMigrations.currentVersion,
      );

      final preferences = await _readWhitelistPreferences();
      final packageInfo =
          await (_packageInfo?.call() ?? PackageInfo.fromPlatform());
      final exportedAt = DateTime.now().toUtc();
      final manifest = <String, dynamic>{
        'format': kBackupFormat,
        'formatVersion': kBackupFormatVersion,
        'appVersion': packageInfo.version,
        'dbSchemaVersion': DatabaseMigrations.currentVersion,
        'exportedAt': exportedAt.toIso8601String(),
        'included': {
          'database': true,
          'databaseFile': kDatabaseFileName,
          'preferencesFile': kPreferencesFileName,
          'preferenceKeys': preferences.keys.toList()..sort(),
        },
        'excluded': kBackupExcludedScopes,
      };

      final archive = Archive()
        ..addFile(ArchiveFile.string(kManifestFileName, jsonEncode(manifest)))
        ..addFile(
            ArchiveFile.string(kPreferencesFileName, jsonEncode(preferences)))
        ..addFile(ArchiveFile(kDatabaseFileName, await databaseCopy.length(),
            await databaseCopy.readAsBytes()));
      final encoded = ZipEncoder().encode(archive);
      if (encoded == null) {
        throw const BackupException('export_failed', '备份文件打包失败，请重试');
      }
      if (encoded.length > _maxArchiveBytes) {
        throw const BackupException(
            'backup_too_large', '备份文件超过 512 MB，无法导出，请先清理不需要的数据');
      }

      return BackupPackage(
        bytes: Uint8List.fromList(encoded),
        exportedAt: exportedAt,
        includedPreferenceCount: preferences.length,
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
    if (await input.length() > _maxArchiveBytes) {
      throw const BackupException('backup_too_large', '备份文件超过 512 MB，无法恢复');
    }

    final _BackupPayload payload;
    try {
      payload = _decodeAndValidateBackup(await input.readAsBytes());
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
      await _validateDatabaseFile(
        stagedDatabase,
        expectedSchemaVersion: payload.schemaVersion,
      );
      // 即使是外部制作的备份，也不允许明文 API Key 随数据库进入本机。
      await _sanitizeDatabaseCopy(stagedDatabase);

      final currentPreferences = await _readWhitelistPreferences();
      await _connection.checkpointWal();
      await _connection.close();

      rollbackDirectory = await _createRollbackDirectory();
      await _copyDatabaseFilesTo(rollbackDirectory);
      final journal = _RestoreJournal(
        databasePath: await _resolveDatabasePath(),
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
        await _verifyReopenedDatabase();
      } catch (_) {
        await _rollbackRestore(journal, replacementStarted);
        replacementStarted = false;
        await _connection.reopen(databasePath: journal.databasePath);
        throw const BackupException(
            'restore_failed', '恢复后的数据库无法读取，已自动回滚到恢复前数据');
      }

      try {
        await _applyPreferences(payload.preferences);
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
        final journal = _RestoreJournal.read(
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
        final journal = _RestoreJournal.read(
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

  Uint8List _decodeZipEntryBounded(ZipFile file, int remaining) {
    final raw = file.rawContent;
    final declaredSize = file.uncompressedSize ?? -1;
    if (raw == null || declaredSize < 0 || declaredSize > remaining) {
      throw const BackupException('backup_too_large', '备份内容过大，无法恢复');
    }

    final Uint8List bytes;
    if (file.compressionMethod == ZipFile.zipCompressionStore) {
      if (raw.length != declaredSize) {
        throw const BackupException('corrupt_backup', '备份文件损坏或压缩数据不完整');
      }
      bytes = raw.toUint8List();
    } else {
      final builder = BytesBuilder(copy: false);
      final sink = _BoundedBytesSink(builder, remaining);
      try {
        final input = ZLibDecoder(raw: true).startChunkedConversion(sink);
        input.add(raw.toUint8List());
        input.close();
      } on BackupException {
        rethrow;
      } catch (_) {
        throw const BackupException('corrupt_backup', '备份文件损坏或压缩数据不完整');
      }
      bytes = builder.takeBytes();
    }
    if (bytes.length != declaredSize || getCrc32(bytes) != file.crc32) {
      throw const BackupException('corrupt_backup', '备份文件损坏或校验失败');
    }
    return bytes;
  }

  _BackupPayload _decodeAndValidateBackup(Uint8List bytes) {
    if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4b) {
      throw const BackupException(
          'corrupt_backup', '备份文件损坏或不是有效的 .whimread 文件');
    }

    const required = {
      kManifestFileName,
      kDatabaseFileName,
      kPreferencesFileName
    };
    final ZipDirectory directory;
    try {
      // 先读中央目录并检查声明大小，避免 verify:true 在检查上限前完整
      // 解压恶意高压缩比条目。这里只读取压缩字节，不触发 content 解压。
      directory = ZipDirectory.read(InputStream(bytes));
    } catch (_) {
      throw const BackupException('corrupt_backup', '备份文件损坏或压缩数据不完整');
    }

    final seen = <String>{};
    final entries = <String, ZipFile>{};
    var uncompressedSize = 0;
    if (directory.fileHeaders.length != required.length) {
      throw const BackupException('invalid_structure', '备份结构无效：文件数量不正确');
    }
    for (final header in directory.fileHeaders) {
      final file = header.file;
      if (file == null ||
          !required.contains(file.filename) ||
          !seen.add(file.filename) ||
          (header.generalPurposeBitFlag & 0x1) != 0 ||
          (file.compressionMethod != ZipFile.zipCompressionStore &&
              file.compressionMethod != ZipFile.zipCompressionDeflate)) {
        throw const BackupException(
            'invalid_structure', '备份结构无效：包含未知文件、重复文件、加密或不受支持的压缩条目');
      }
      final size = file.uncompressedSize ?? -1;
      uncompressedSize += size;
      if (size < 0 || uncompressedSize > _maxUncompressedBytes) {
        throw const BackupException('backup_too_large', '备份内容过大，无法恢复');
      }
      entries[file.filename] = file;
    }
    if (seen.length != required.length || !seen.containsAll(required)) {
      throw const BackupException('invalid_structure',
          '备份结构不完整：必须包含 manifest.json、database.sqlite 和 preferences.json');
    }

    final decoded = <String, Uint8List>{};
    var remaining = _maxUncompressedBytes;
    for (final entry in entries.entries) {
      decoded[entry.key] = _decodeZipEntryBounded(entry.value, remaining);
      remaining -= decoded[entry.key]!.length;
    }

    final Map<String, dynamic> manifest;
    final Map<String, dynamic> preferences;
    final List<int> databaseBytes;
    try {
      manifest = jsonDecode(utf8.decode(decoded[kManifestFileName]!))
          as Map<String, dynamic>;
      preferences = jsonDecode(utf8.decode(decoded[kPreferencesFileName]!))
          as Map<String, dynamic>;
      databaseBytes = decoded[kDatabaseFileName]!;
    } catch (_) {
      throw const BackupException('corrupt_backup', '备份内容损坏或无法解析');
    }

    if (manifest['format'] != kBackupFormat ||
        manifest['formatVersion'] != kBackupFormatVersion) {
      throw const BackupException(
          'unsupported_format', '备份格式版本不兼容，请使用支持该格式的新版应用');
    }
    final schemaVersion = manifest['dbSchemaVersion'];
    if (schemaVersion is! int || schemaVersion < 1) {
      throw const BackupException('invalid_manifest', '备份清单中的数据库版本无效');
    }
    if (schemaVersion > DatabaseMigrations.currentVersion) {
      throw BackupException(
        'database_too_new',
        '备份来自更新版本的应用（数据库 v$schemaVersion），当前应用最高支持 v${DatabaseMigrations.currentVersion}，请升级应用后重试',
      );
    }
    if (manifest['appVersion'] is! String ||
        (manifest['appVersion'] as String).isEmpty) {
      throw const BackupException('invalid_manifest', '备份清单缺少应用版本');
    }
    final exportedAt =
        DateTime.tryParse(manifest['exportedAt']?.toString() ?? '');
    if (exportedAt == null) {
      throw const BackupException('invalid_manifest', '备份清单中的导出时间无效');
    }

    final included = manifest['included'];
    final excluded = manifest['excluded'];
    if (included is! Map<String, dynamic> ||
        included['database'] != true ||
        included['databaseFile'] != kDatabaseFileName ||
        included['preferencesFile'] != kPreferencesFileName ||
        included['preferenceKeys'] is! List ||
        excluded is! List ||
        !kBackupExcludedScopes.every(excluded.contains)) {
      throw const BackupException('invalid_manifest', '备份清单的包含或排除范围无效');
    }
    final declaredKeys =
        (included['preferenceKeys'] as List).map((e) => e.toString()).toSet();
    if (declaredKeys.length != (included['preferenceKeys'] as List).length ||
        declaredKeys.difference(kBackupPreferenceKeys).isNotEmpty ||
        !declaredKeys.containsAll(preferences.keys)) {
      throw const BackupException('invalid_preferences', '备份包含白名单之外的偏好，已拒绝恢复');
    }
    for (final entry in preferences.entries) {
      if (!_isValidPreference(entry.key, entry.value)) {
        throw const BackupException(
            'invalid_preferences', '备份包含白名单之外的偏好或偏好类型无效，已拒绝恢复');
      }
    }

    if (databaseBytes.length < 16 ||
        utf8.decode(databaseBytes.sublist(0, 16), allowMalformed: true) !=
            'SQLite format 3\u0000') {
      throw const BackupException('corrupt_database', '备份中的数据库文件损坏');
    }

    return _BackupPayload(
      preferences: Map<String, dynamic>.from(preferences),
      databaseBytes: Uint8List.fromList(databaseBytes),
      schemaVersion: schemaVersion,
    );
  }

  Future<Map<String, dynamic>> _readWhitelistPreferences() async {
    final prefs = await _preferencesService.getInstance();
    final result = <String, dynamic>{};
    for (final key in kBackupPreferenceKeys) {
      final value = prefs.get(key);
      if (value != null) result[key] = value;
    }
    return result;
  }

  Future<void> _applyPreferences(Map<String, dynamic> desired) async {
    final prefs = await _preferencesService.getInstance();
    for (final key in kBackupPreferenceKeys) {
      final value = desired[key];
      final bool success;
      if (value == null) {
        success = await prefs.remove(key);
      } else if (value is bool) {
        success = await prefs.setBool(key, value);
      } else if (value is int) {
        success = await prefs.setInt(key, value);
      } else if (value is double) {
        success = await prefs.setDouble(key, value);
      } else if (value is String) {
        success = await prefs.setString(key, value);
      } else if (value is List && value.every((e) => e is String)) {
        success = await prefs.setStringList(key, List<String>.from(value));
      } else {
        throw const BackupException('invalid_preferences', '备份中的偏好值类型无效');
      }
      if (!success) throw StateError('偏好写入失败: $key');
    }
    await prefs.reload();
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

  Future<Directory> _createRollbackDirectory() async {
    final dbPath = await _resolveDatabasePath();
    final parent = Directory(p.join(p.dirname(dbPath), 'backup_rollbacks'));
    await parent.create(recursive: true);
    return Directory(p.join(parent.path,
            'rollback_${DateTime.now().toIso8601String().replaceAll(':', '-')}_${DateTime.now().microsecondsSinceEpoch}'))
        .create(recursive: true);
  }

  Future<void> _copyDatabaseFilesTo(Directory destination) async {
    final dbPath = await _resolveDatabasePath();
    for (final suffix in _sqliteFileSuffixes) {
      final source = File('$dbPath$suffix');
      if (await source.exists()) {
        await source.copy(p.join(destination.path, 'novel_reader.db$suffix'));
      }
    }
  }

  Future<void> _restoreDatabaseFilesFromRollback(
    _RestoreJournal journal,
  ) async {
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

  Future<void> _rollbackRestore(
    _RestoreJournal journal,
    bool replacementStarted,
  ) async {
    await _connection.close();
    if (!replacementStarted) return;
    await _restoreDatabaseFilesFromRollback(journal);
    // 偏好也必须恢复成功后才清除日志；失败时留给下次启动继续重试。
    await _applyPreferences(journal.previousPreferences);
    await journal.remove();
  }

  /// 应用启动时完成上次恢复中断的回滚。任何未完成日志存在时都不允许把
  /// 缺失/半套数据库当成新库打开；恢复失败会保留日志并阻止空库创建。
  Future<bool> recoverInterruptedRestore() async {
    final dbPath = await _resolveDatabasePath();
    final journalFile = File(_RestoreJournal.pathFor(dbPath));
    if (!await journalFile.exists()) return false;

    final journal = _RestoreJournal.read(
      databasePath: dbPath,
      rollbackPath: p.join(p.dirname(dbPath), 'backup_rollbacks'),
    );
    final stagedExists = await File(journal.stagedPath).exists();
    final needsRollback = journal.phase == 'installed' ||
        (journal.phase == 'installing' && !stagedExists);
    if (!needsRollback) {
      // prepared 尚未改动当前库；installing 且暂存库仍存在，说明 rename
      // 没有发生，当前主库仍是 checkpoint 后的旧库。
      await journal.remove();
      return false;
    }

    await _connection.close();
    await _restoreDatabaseFilesFromRollback(journal);
    await _applyPreferences(journal.previousPreferences);
    await journal.remove();
    return true;
  }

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

  Future<void> _validateDatabaseFile(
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

  Future<void> _createDatabaseSnapshot(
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
    // 再复制主库。导出期间应用仍可能写入，但恢复校验会拒绝损坏快照。
    await sourceDb.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    await source.copy(destination.path);
  }

  Future<void> _sanitizeDatabaseCopy(File file) async {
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

  Future<void> _verifyReopenedDatabase() async {
    final db = await _connection.database;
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

  bool _isValidPreference(String key, Object? value) {
    final kind = _backupPreferenceTypes[key];
    if (kind == null) return false;
    switch (kind) {
      case _PreferenceKind.boolean:
        return value is bool;
      case _PreferenceKind.integer:
        return value is int;
      case _PreferenceKind.double:
        return value is double && value.isFinite;
      case _PreferenceKind.string:
        return value is String;
      case _PreferenceKind.stringList:
        return value is List && value.every((e) => e is String);
      case _PreferenceKind.jsonMap:
      case _PreferenceKind.jsonList:
        if (value is! String) return false;
        try {
          final decoded = jsonDecode(value);
          return kind == _PreferenceKind.jsonMap
              ? decoded is Map<String, dynamic>
              : decoded is List;
        } catch (_) {
          return false;
        }
    }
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

class _BackupPayload {
  const _BackupPayload({
    required this.preferences,
    required this.databaseBytes,
    required this.schemaVersion,
  });

  final Map<String, dynamic> preferences;
  final Uint8List databaseBytes;
  final int schemaVersion;
}

class _RestoreJournal {
  _RestoreJournal({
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

  factory _RestoreJournal.read({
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
        json['phase'] is! String) {
      throw const BackupException(
          'restore_interrupted', '恢复日志无效，请保留应用数据目录并联系开发者');
    }
    return _RestoreJournal(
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

/// ZIP bomb 的硬上限必须在解压过程中执行，不能等完整解压后再检查。
class _BoundedBytesSink implements Sink<List<int>> {
  _BoundedBytesSink(this.builder, this.maxBytes);

  final BytesBuilder builder;
  final int maxBytes;

  @override
  void add(List<int> data) {
    if (builder.length + data.length > maxBytes) {
      throw const BackupException('backup_too_large', '备份内容过大，无法恢复');
    }
    builder.add(data);
  }

  @override
  void close() {}
}
