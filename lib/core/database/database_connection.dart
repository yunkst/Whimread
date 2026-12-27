import 'dart:io' show File;

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import '../interfaces/i_database_connection.dart';
import '../../services/logger_service.dart';
import 'database_migrations.dart';

/// 数据库连接管理类
///
/// 职责：
/// - 管理数据库连接的初始化和生命周期
/// - 处理数据库版本升级和迁移
/// - 提供单例模式的数据库实例访问
///
/// 架构说明：
/// - 实现 IDatabaseConnection 接口
/// - 单例模式，确保全局只有一个数据库连接实例
/// - 惰性初始化，首次访问时才创建数据库连接
/// - 迁移逻辑委托给 DatabaseMigrations，保持单一数据源
class DatabaseConnection implements IDatabaseConnection {
  // ==================== 单例模式 ====================

  static DatabaseConnection? _instance;
  static Database? _database;

  /// 初始化屏障：保证并发调用 `database` getter 时 `_initDatabase` 只执行一次，
  /// 消除"两个调用同时看到 _database == null → 各自初始化 → 第二次抛 database
  /// already open"的 TOCTOU 竞态。
  static Future<Database>? _initCompleter;

  /// 私有构造函数，防止外部直接创建实例
  DatabaseConnection._internal();

  /// 工厂构造函数，返回单例实例
  factory DatabaseConnection() {
    _instance ??= DatabaseConnection._internal();
    return _instance!;
  }

  /// 测试用构造函数 - 使用外部提供的数据库实例
  ///
  /// 这个构造函数仅用于测试，允许注入内存数据库
  /// 避免单例模式导致的测试隔离问题
  factory DatabaseConnection.forTesting(Database testDatabase) {
    // 设置全局静态数据库实例
    _database = testDatabase;
    final connection = DatabaseConnection._internal();
    return connection;
  }

  /// 重置单例状态（仅测试使用）
  ///
  /// 关闭当前持有的数据库连接并清空 [_instance] / [_database] 静态字段，
  /// 确保下一个 `DatabaseConnection()` 工厂调用会构造全新实例、打开新连接。
  ///
  /// 用例：使用真实文件 DB 的测试（如 backup_service_test）在 setUp/tearDown
  /// 调用本方法，强制跨测试隔离——否则前一个测试的 stale handle 会让
  /// 下一次 openDatabase 拿到不一致状态（如缺表的空 DB，迁移失败）。
  @visibleForTesting
  static Future<void> resetInstance() async {
    await _database?.close();
    _database = null;
    _initCompleter = null;
    _instance = null;
  }

  // ==================== IDatabaseConnection 接口实现 ====================

  @override
  bool get isInitialized => _database != null;

  @override
  Future<Database> get database {
    final existing = _database;
    if (existing != null) return Future.value(existing);
    // Completer 屏障：并发调用共享同一次初始化 Future
    return _initCompleter ??= () async {
      try {
        final db = await _initDatabase();
        _database = db;
        return db;
      } catch (e) {
        // 初始化失败要清掉 completer，让下一次调用能重试，
        // 否则失败的 Future 会被永久缓存
        _initCompleter = null;
        rethrow;
      }
    }();
  }

  @override
  Future<void> initialize() async {
    await database; // 触发初始化
  }

  @override
  Future<void> close() async {
    await _database?.close();
    _database = null;
    // 必须同时清掉初始化屏障，否则 close 后再调 `database` getter 会拿到
    // 指向已关闭旧库的已完成 Future——openDatabase 不会执行，恢复备份的
    // 「损坏库 → 回滚」分支永远不会触发（backup_service_test 回滚用例）。
    _initCompleter = null;
  }

  // ==================== 数据库初始化 ====================

  /// 检查是否为Web平台
  bool get isWebPlatform => kIsWeb;

  /// 初始化数据库连接
  Future<Database> _initDatabase({
    String? databasePath,
    bool allowRestoreJournal = false,
  }) async {
    try {
      if (kIsWeb) {
        throw Exception('Database is not supported on web platform');
      }

      final path =
          databasePath ?? join(await getDatabasesPath(), 'novel_reader.db');
      if (!allowRestoreJournal &&
          await File('$path.restore-journal.json').exists()) {
        throw StateError('检测到未完成的备份恢复，已阻止打开数据库；请重启应用完成回滚');
      }

      final db = await openDatabase(
        path,
        version: DatabaseMigrations.currentVersion,
        onConfigure: _onConfigure,
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      );
      return db;
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '数据库初始化失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['database', 'init', 'failed'],
      );
      rethrow;
    }
  }

  /// 数据库配置回调
  ///
  /// sqflite 在打开连接（且在 onCreate/onUpgrade 之前）调用一次，
  /// 是设置 per-connection PRAGMA 的标准位置。SQLite 默认关闭
  /// foreign_keys，这里统一开启，让 chat_messages → chat_sessions 等
  /// 表的 ON DELETE CASCADE 生效。与测试侧 [setupInMemoryDb] 保持一致。
  Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
  }

  /// 数据库创建回调
  ///
  /// 新安装时调用：创建 v1 基础表，然后通过 DatabaseMigrations 逐步升级到最新版本。
  /// 这样新安装用户的数据库状态与升级用户完全一致。
  Future<void> _onCreate(Database db, int version) async {
    try {
      await DatabaseMigrations.createV1Tables(db);
      await DatabaseMigrations.upgrade(db, 1, version);

      LoggerService.instance.i(
        '数据库初始化成功，已升级到版本 $version',
        category: LogCategory.database,
        tags: ['database', 'create', 'success'],
      );
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '数据库创建失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['database', 'create', 'failed'],
      );
      rethrow;
    }
  }

  /// 数据库升级回调
  ///
  /// 处理数据库版本升级，支持从旧版本平滑升级到新版本
  /// 委托给 DatabaseMigrations 执行实际迁移逻辑
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    try {
      await DatabaseMigrations.upgrade(db, oldVersion, newVersion);
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '❌ 数据库升级失败: v$oldVersion → v$newVersion: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['database', 'upgrade', 'failed'],
      );
      rethrow;
    }
  }

  /// 当前生产数据库的绝对路径。
  ///
  /// 备份/恢复服务用它将 SQLite 主库与 `-wal` / `-shm` 作为一组文件处理。
  Future<String> get databasePath async {
    final databasePath = await getDatabasesPath();
    return join(databasePath, 'novel_reader.db');
  }

  /// 将 WAL 中已提交事务合并进主库并截断 WAL，确保导出的主库文件一致。
  /// checkpoint 返回 `busy != 0` 表示仍有事务占用，此时不能安全复制数据库。
  Future<void> checkpointWal() async {
    final db = await database;
    final rows = await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    if (rows.isNotEmpty && (rows.first['busy'] as int? ?? 0) != 0) {
      throw StateError('SQLite WAL checkpoint 正忙，请稍后重试');
    }
  }

  /// 关闭旧连接并按当前 schema 重新打开，供原子替换数据库后使用。
  ///
  /// [databasePath] 可显式指定恢复后的文件路径；生产默认使用 sqflite 数据库目录。
  Future<void> reopen({
    String? databasePath,
    bool allowRestoreJournal = false,
  }) async {
    await close();
    if (databasePath == null) {
      await initialize();
      return;
    }
    _database = await _initDatabase(
      databasePath: databasePath,
      allowRestoreJournal: allowRestoreJournal,
    );
    _initCompleter = null;
  }

  /// 修复数据库：重新执行所有迁移，补全缺失的表/列/索引
  ///
  /// 非破坏性操作，不会删除现有数据。
  /// 适用于数据库损坏、缺少表或列的修复场景。
  Future<void> repairDatabase() async {
    final db = await database;
    await DatabaseMigrations.repair(db);
    LoggerService.instance.i(
      '数据库修复完成',
      category: LogCategory.database,
      tags: ['database', 'repair', 'success'],
    );
  }
}
