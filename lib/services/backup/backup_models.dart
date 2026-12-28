import 'dart:typed_data';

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
/// `BackupService.writeBackupPackage` 将同一份 bytes 写到返回路径。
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
