import '../core/database/database_connection.dart';

/// 数据库修复用例：重新执行迁移，补全缺失的表和列。
///
/// 由设置页通过 Provider 调用，避免 UI 层直接持有 [DatabaseConnection]。
class DatabaseRepairService {
  final DatabaseConnection _connection;

  const DatabaseRepairService(this._connection);

  Future<void> repair() => _connection.repairDatabase();
}
