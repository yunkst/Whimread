import 'package:sqflite/sqflite.dart';
import 'migrations/migration_helpers.dart';
import 'migrations/v1_baseline.dart';
import 'migrations/v2_to_v20.dart';
import 'migrations/v21_to_v40.dart';
import 'migrations/v41_to_v59.dart';

/// 数据库迁移逻辑单例
///
/// 职责：
/// - 提供 v1 基础表创建逻辑
/// - 提供 v1 → currentVersion 完整迁移逻辑
/// - 两个逻辑均由 DatabaseConnection 和 TestDatabaseSetup 共享调用
///
/// 迁移步骤按版本段拆分在 `migrations/` 目录，本类保留门面方法并按原顺序调用。
///
/// 设计原则：单一数据源，避免迁移逻辑重复维护
class DatabaseMigrations {
  /// 当前数据库版本
  static const int currentVersion = 59;

  /// ========== v1 基础表创建 ==========
  /// 新安装时调用，与升级逻辑共同构建完整数据库

  /// 创建 v1 基础表
  ///
  /// 仅创建最早版本的核心字段，不含后续迁移添加的字段。
  /// 创建完成后会调用 [upgrade] 将数据库升级到最新版本。
  static Future<void> createV1Tables(Database db) async {
    await createV1BaselineTables(db);
  }

  /// ========== 数据库升级逻辑 ==========
  /// 从指定版本升级到 [toVersion]

  /// 执行数据库升级
  ///
  /// 核心方法：执行从 [fromVersion] 到 [toVersion] 的所有迁移。
  /// 入口：
  /// - 新安装：fromVersion=1
  /// - 版本升级：由 sqflite 的 onUpgrade 回调传入
  ///
  /// 每个版本一个事务：版本内任一语句失败时整版本回滚，
  /// 避免设备断电/磁盘满时 schema 处于半完成的中间态。
  static Future<void> upgrade(
      Database db, int fromVersion, int toVersion) async {
    final startTime = DateTime.now();

    // 执行每个版本的迁移
    for (int version = fromVersion + 1; version <= toVersion; version++) {
      logMigration('开始迁移 v${version - 1} → v$version...');
      // v31 需要开启 foreign_keys，但 SQLite 的 `PRAGMA foreign_keys`
      // 在事务内是 no-op（只允许在事务外启用/禁用），因此必须在
      // 开事务之前执行；迁移体内的同语句保持幂等，两种调用方式都正确。
      if (version == 31) {
        await db.execute('PRAGMA foreign_keys = ON');
      }
      await db.transaction((txn) async {
        await _migrateToVersion(txn, version);
      });
      logMigration('迁移完成 v$version');
    }

    final duration = DateTime.now().difference(startTime);
    logMigration(
        '数据库升级成功: v$fromVersion → v$toVersion, 耗时${duration.inMilliseconds}ms');
  }

  /// 升级到指定版本
  ///
  /// 每个版本一个迁移块，版本号对应数据库 schema 版本。
  /// 迁移使用 `IF NOT EXISTS` / `IF NOT EXISTS` 等安全写法，
  /// 确保在已有表/字段时不报错。
  ///
  /// 调用方（[upgrade]）已经把整个版本包进事务，方法内不应再开新事务。
  /// 参数改为 `DatabaseExecutor` 以兼容事务内的 `txn`。
  static Future<void> _migrateToVersion(
      DatabaseExecutor db, int version) async {
    if (version >= 2 && version <= 20) {
      await migrateV2ToV20(db, version);
    } else if (version >= 21 && version <= 40) {
      await migrateV21ToV40(db, version);
    } else if (version >= 41 && version <= 59) {
      await migrateV41ToV59(db, version);
    }
  }

  /// 修复数据库：重新执行 v1→currentVersion 所有迁移
  ///
  /// 目标是非破坏性补齐缺失的表/列/索引。适用于数据库损坏、缺少表或列的
  /// 修复场景。旧版本中 v32/v35 的 DROP 重建与 v59 的旧标注搬运均已加
  /// 结构/状态守卫：当前 schema 已就位时直接跳过，不会清空聊天记录/人物
  /// 关系，也不会让已删除的旧笔记复活（2026-12-23 审计修复）。
  /// 例外：v51 会 DROP 死表（chat_scenes/prompt_history/prompt_tag_history）
  /// 并归一 media_items 遗留来源；v54 删除已下线生图后端行——重复执行无
  /// 业务数据副作用。
  static Future<void> repair(Database db) async {
    // repair 只补后续迁移缺失的表/列/索引，不负责重建被删除的 v1 核心表。
    // 先做只读前置校验，避免迁移中途创建部分新表后才失败，留下更难修复的混合库。
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    final names =
        rows.map((row) => row['name'] as String?).whereType<String>().toSet();
    const requiredV1Tables = {
      'bookshelf',
      'chapter_cache',
      'novel_chapters',
      'characters',
    };
    final missing = requiredV1Tables.difference(names);
    if (missing.isNotEmpty) {
      throw StateError(
        '数据库修复失败：缺少 v1 核心基线表 ${missing.toList()..sort()}。'
        '为避免生成不完整数据库，已停止修复；请保留现场并从有效备份恢复。',
      );
    }
    logMigration('开始数据库修复（检查并补全缺失的表/列/索引）...');
    await upgrade(db, 1, currentVersion);
    logMigration('数据库修复完成');
  }
}
