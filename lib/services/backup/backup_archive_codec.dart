import 'dart:convert';
import 'dart:io' show ZLibDecoder;
import 'dart:typed_data';

import 'package:archive/archive.dart' hide ZLibDecoder;

import 'backup_models.dart';
import 'backup_preferences_snapshot.dart';

/// 本地备份文件格式标识。
const String kBackupFormat = 'whimread-backup';

/// 当前备份格式版本。只有相同的格式版本可以恢复。
const int kBackupFormatVersion = 1;

const String kManifestFileName = 'manifest.json';
const String kDatabaseFileName = 'database.sqlite';
const String kPreferencesFileName = 'preferences.json';
const String kBackupFileExtension = 'whimread';

/// 备份包明确声明排除的范围，同时用于恢复时的结构校验。
const List<String> kBackupExcludedScopes = [
  'api_keys',
  'secure_storage',
  'logs',
  'cache',
  'media_files',
  'non_whitelisted_preferences',
];

/// 已解包并通过结构与清单校验的备份内容。
class BackupArchivePayload {
  const BackupArchivePayload({
    required this.preferences,
    required this.databaseBytes,
    required this.schemaVersion,
  });

  final Map<String, dynamic> preferences;
  final Uint8List databaseBytes;
  final int schemaVersion;
}

/// `.whimread` ZIP 容器编解码、manifest 生成与校验。
///
/// 解包阶段先按中央目录声明的长度执行上限检查，再在解压过程中持续限流，
/// 避免恶意高压缩比 ZIP 在完整性校验前耗尽内存。
class BackupArchiveCodec {
  const BackupArchiveCodec({required this.currentSchemaVersion});

  final int currentSchemaVersion;

  static const int maxArchiveBytes = 512 * 1024 * 1024;
  static const int maxUncompressedBytes = 1024 * 1024 * 1024;

  /// 按当前格式生成备份包。
  BackupPackage encode({
    required Uint8List databaseBytes,
    required Map<String, dynamic> preferences,
    required String appVersion,
    required DateTime exportedAt,
  }) {
    final manifest = <String, dynamic>{
      'format': kBackupFormat,
      'formatVersion': kBackupFormatVersion,
      'appVersion': appVersion,
      'dbSchemaVersion': currentSchemaVersion,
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
      ..addFile(
          ArchiveFile(kDatabaseFileName, databaseBytes.length, databaseBytes));
    final encoded = ZipEncoder().encode(archive);
    if (encoded == null) {
      throw const BackupException('export_failed', '备份文件打包失败，请重试');
    }
    if (encoded.length > maxArchiveBytes) {
      throw const BackupException(
          'backup_too_large', '备份文件超过 512 MB，无法导出，请先清理不需要的数据');
    }

    return BackupPackage(
      bytes: Uint8List.fromList(encoded),
      exportedAt: exportedAt,
      includedPreferenceCount: preferences.length,
    );
  }

  /// 解包并逐层校验 ZIP 结构、manifest、偏好白名单与数据库文件头。
  BackupArchivePayload decodeAndValidate(Uint8List bytes) {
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
      if (size < 0 || uncompressedSize > maxUncompressedBytes) {
        throw const BackupException('backup_too_large', '备份内容过大，无法恢复');
      }
      entries[file.filename] = file;
    }
    if (seen.length != required.length || !seen.containsAll(required)) {
      throw const BackupException('invalid_structure',
          '备份结构不完整：必须包含 manifest.json、database.sqlite 和 preferences.json');
    }

    final decoded = <String, Uint8List>{};
    var remaining = maxUncompressedBytes;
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
    if (schemaVersion > currentSchemaVersion) {
      throw BackupException(
        'database_too_new',
        '备份来自更新版本的应用（数据库 v$schemaVersion），当前应用最高支持 v$currentSchemaVersion，请升级应用后重试',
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
    BackupPreferencesSnapshot.validateRestorePreferences(
      declaredKeys: included['preferenceKeys'] as List,
      preferences: preferences,
    );

    if (databaseBytes.length < 16 ||
        utf8.decode(databaseBytes.sublist(0, 16), allowMalformed: true) !=
            'SQLite format 3\u0000') {
      throw const BackupException('corrupt_database', '备份中的数据库文件损坏');
    }

    return BackupArchivePayload(
      preferences: Map<String, dynamic>.from(preferences),
      databaseBytes: Uint8List.fromList(databaseBytes),
      schemaVersion: schemaVersion,
    );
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
