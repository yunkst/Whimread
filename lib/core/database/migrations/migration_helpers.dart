import 'package:sqflite/sqflite.dart';
import '../../../services/logger_service.dart';

/// 数据库迁移共享辅助方法。

/// 安全添加列（如果不存在）
Future<void> addColumnIfNotExists(
    DatabaseExecutor db, String table, String column, String type) async {
  _assertSafeIdentifier(table, role: 'table');
  _assertSafeIdentifier(column, role: 'column');
  try {
    final columns = await db.rawQuery("PRAGMA table_info($table)");
    final hasColumn = columns.any((c) => c['name'] == column);
    if (!hasColumn) {
      await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
    }
  } catch (e, stackTrace) {
    LoggerService.instance.w(
      '添加列失败: $table.$column - $e',
      stackTrace: stackTrace.toString(),
      category: LogCategory.database,
      tags: ['migration', 'add_column', 'failed'],
    );
    rethrow;
  }
}

/// 安全创建索引（如果不存在）
///
/// [columnExpr] 是索引的列表达式，直接拼入 `ON table(...)`：
/// - 单列：`'scenarioId'`（向后兼容旧调用）
/// - 复合列：`'scenarioId, updatedAt DESC'`（不带外层括号，模板会加）
Future<void> createIndexIfNotExists(DatabaseExecutor db, String indexName,
    String table, String columnExpr) async {
  _assertSafeIdentifier(indexName, role: 'indexName');
  _assertSafeIdentifier(table, role: 'table');
  try {
    final indexes = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='index' AND name = ?",
        [indexName]);
    if (indexes.isEmpty) {
      await db.execute(
          'CREATE INDEX IF NOT EXISTS $indexName ON $table($columnExpr)');
    }
  } catch (e, stackTrace) {
    LoggerService.instance.w(
      '创建索引失败: $indexName on $table.$columnExpr - $e',
      stackTrace: stackTrace.toString(),
      category: LogCategory.database,
      tags: ['migration', 'create_index', 'failed'],
    );
    rethrow;
  }
}

/// 安全重命名字段（如果旧字段存在且新字段不存在）
///
/// SQLite 不支持直接重命名列，使用重建表的方式实现。
/// 重建时通过 `PRAGMA table_info` 还原每列的类型 / NOT NULL / 默认值 /
/// 主键约束，避免旧实现只取列名导致约束丢失（PRIMARY KEY、NOT NULL、
/// UNIQUE、DEFAULT 全部丢失，重建后的表是"裸列"）。
Future<void> renameColumnIfExists(
  DatabaseExecutor db,
  String table,
  String oldColumn,
  String newColumn,
  String newColumnType,
) async {
  _assertSafeIdentifier(table, role: 'table');
  _assertSafeIdentifier(oldColumn, role: 'oldColumn');
  _assertSafeIdentifier(newColumn, role: 'newColumn');
  try {
    // 检查旧字段是否存在，新字段是否不存在
    final tableInfo = await db.rawQuery("PRAGMA table_info($table)");
    final hasOldColumn = tableInfo.any((c) => c['name'] == oldColumn);
    final hasNewColumn = tableInfo.any((c) => c['name'] == newColumn);

    if (!hasOldColumn || hasNewColumn) return;

    // 还原每列的完整定义（列名 + 类型 + 约束），其中目标列替换为新名/新类型。
    final newColumnDefs = <String>[];
    for (final col in tableInfo) {
      final name = col['name'] as String;
      if (name == oldColumn) {
        newColumnDefs.add(_buildColumnDef(newColumn, newColumnType));
      } else {
        newColumnDefs.add(_buildColumnDef(
          name,
          _reconstructColumnDef(col),
        ));
      }
    }

    // 旧列名顺序用于 INSERT ... SELECT * 的列对齐
    final oldColumnList = tableInfo.map((c) => c['name'] as String).join(', ');

    await db.execute('''
        CREATE TABLE ${table}_new (
          ${newColumnDefs.join(',\n          ')}
        )
      ''');

    await db.execute('''
        INSERT INTO ${table}_new ($oldColumnList)
        SELECT $oldColumnList FROM $table
      ''');

    await db.execute('DROP TABLE $table');
    await db.execute('ALTER TABLE ${table}_new RENAME TO $table');

    logMigration('数据库迁移: 重命名 $table.$oldColumn → $newColumn');
  } catch (e, stackTrace) {
    LoggerService.instance.w(
      '重命名字段失败: $table.$oldColumn → $newColumn - $e',
      stackTrace: stackTrace.toString(),
      category: LogCategory.database,
      tags: ['migration', 'rename_column', 'failed'],
    );
    rethrow;
  }
}

/// 从 `PRAGMA table_info` 单行还原列定义字符串（类型 + 约束）。
///
/// `PRAGMA table_info` 每行含 cid/name/type/notnull/dflt_value/pk。
/// 注意：UNIQUE / 外键等表级约束不在 table_info 中，重建表会丢失它们，
/// 因此本方法仅还原 PRIMARY KEY / NOT NULL / DEFAULT —— 对内部迁移
/// 够用；涉及复杂约束的表不应走列重命名路径。
String _reconstructColumnDef(Map<String, Object?> col) {
  final type = (col['type'] as String?)?.trim();
  final typePart = (type == null || type.isEmpty) ? '' : type;
  final notNull = (col['notnull'] as int?) == 1;
  final dflt = col['dflt_value'] as String?;
  final pk = (col['pk'] as int?) ?? 0;

  final parts = <String>[typePart];
  if (pk > 0) parts.add('PRIMARY KEY AUTOINCREMENT');
  if (notNull) parts.add('NOT NULL');
  if (dflt != null) parts.add('DEFAULT $dflt');

  // parts[0] 可能是空串（无类型列），过滤后 join
  final def = parts.where((s) => s.isNotEmpty).join(' ');
  return def.isEmpty ? '' : def;
}

/// 拼接 "列名 列定义"，空定义时仅返回列名。
String _buildColumnDef(String name, String def) {
  return def.isEmpty ? name : '$name $def';
}

/// 校验 SQL 标识符（表名/列名/索引名）安全 — 只允许字母、数字、下划线，
/// 且必须以字母或下划线开头。SQLite 标识符本身不支持包含特殊字符，
/// 通过此函数可在静态分析时拒绝非法拼接，防止把用户输入拼到 DDL。
void _assertSafeIdentifier(String name, {String role = 'identifier'}) {
  final ok = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(name);
  if (!ok) {
    throw ArgumentError.value(
        name, role, 'SQL identifier 包含非法字符（仅允许字母/数字/下划线）');
  }
}

/// 记录日志（统一使用 LoggerService）
void logMigration(String message) {
  try {
    LoggerService.instance.i(
      message,
      category: LogCategory.database,
      tags: ['migration'],
    );
  } catch (_) {
    // LoggerService 未初始化时静默忽略
  }
}
