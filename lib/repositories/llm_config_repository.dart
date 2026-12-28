import 'package:sqflite/sqflite.dart' show Database, DatabaseExecutor;

import '../../core/interfaces/repositories/i_llm_config_repository.dart';
import '../../models/llm_provider_config.dart';
import '../../services/llm_config/provider_key_store.dart';
import '../../services/logger_service.dart';
import 'base_repository.dart';

/// LLM 供应商配置仓库（直连模式）
///
/// - 名称 / 地址 / 模型 / 排序 / is_default 存 `llm_configs` 表（v29 起既有表）；
/// - API Key 只存 [ProviderKeyStore]（安全存储），表的 `api_key` 列恒为空；
/// - Key 同时绑定规范化 endpoint，避免恢复备份后把本机 Key 发往新地址。
class LlmConfigRepository extends BaseRepository
    implements ILlmConfigRepository {
  static const String _table = 'llm_configs';

  final ProviderKeyStore _keyStore;

  LlmConfigRepository({
    required super.dbConnection,
    required ProviderKeyStore keyStore,
  }) : _keyStore = keyStore;

  ProviderKeyBindingStore? get _bindingStore =>
      _keyStore is ProviderKeyBindingStore
          ? _keyStore as ProviderKeyBindingStore
          : null;

  Future<String?> _readKeyStrict(int id) =>
      _bindingStore?.readStrict(id) ?? _keyStore.read(id);

  Future<String?> _readBinding(int id) =>
      _bindingStore?.readEndpointBinding(id) ?? Future<String?>.value();

  Future<void> _writeBinding(int id, String endpoint) async {
    await _bindingStore?.writeEndpointBinding(id, endpoint);
  }

  Future<void> _deleteBinding(int id) async {
    await _bindingStore?.deleteEndpointBinding(id);
  }

  @override
  Future<List<LlmProviderConfig>> getAll() {
    return guard('llm_config.getAll', () async {
      final db = await database;
      await _normalizeDefaults(db);
      final rows = await db.query(_table, orderBy: 'sort_order ASC, id ASC');
      final result = <LlmProviderConfig>[];
      for (final row in rows) {
        result.add(await _hydrate(row));
      }
      return result;
    });
  }

  @override
  Future<LlmProviderConfig?> getById(int id) {
    return guard('llm_config.getById', () async {
      final db = await database;
      final rows =
          await db.query(_table, where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return null;
      return _hydrate(rows.first);
    });
  }

  @override
  Future<LlmProviderConfig?> getDefault() {
    return guard('llm_config.getDefault', () async {
      final db = await database;
      await _normalizeDefaults(db);
      final rows = await db.query(_table,
          where: 'is_default = ?', whereArgs: [1], orderBy: 'id ASC', limit: 1);
      if (rows.isEmpty) return null;
      return _hydrate(rows.first);
    });
  }

  @override
  Future<int> save(LlmProviderConfig config) {
    return guard('llm_config.save', () async {
      final db = await database;
      final now = DateTime.now().millisecondsSinceEpoch;
      final oldRow = config.id == null ? null : await _rowById(db, config.id!);
      final oldDefaults = await db.query(
        _table,
        columns: ['id', 'is_default'],
        where: 'is_default = ?',
        whereArgs: [1],
        orderBy: 'id ASC',
      );
      final oldKey =
          oldRow == null ? null : await _readKeyStrict(oldRow['id'] as int);
      final oldBinding =
          oldRow == null ? null : await _readBinding(oldRow['id'] as int);

      late final int id;
      await db.transaction((txn) async {
        await _normalizeDefaults(txn);
        if (config.id == null) {
          id = await txn.insert(_table, {
            ...config.toMap(),
            'created_at': now,
            'updated_at': now,
          });
          LoggerService.instance.i(
            '新增 LLM 供应商: "${config.name}" (id=$id)',
            category: LogCategory.database,
            tags: ['llm_provider', 'insert'],
          );
        } else {
          id = config.id!;
          final affected = await txn.update(
            _table,
            {
              'name': config.name,
              'api_url': config.apiUrl,
              // 清空历史遗留列：真 Key 只走安全存储
              'api_key': '',
              'model': config.model,
              'is_default': config.isDefault ? 1 : 0,
              'sort_order': config.sortOrder,
              'updated_at': now,
            },
            where: 'id = ?',
            whereArgs: [id],
          );
          if (affected == 0) {
            throw StateError('LLM 供应商不存在或已被删除');
          }
          LoggerService.instance.i(
            '更新 LLM 供应商: "${config.name}" (id=$id)',
            category: LogCategory.database,
            tags: ['llm_provider', 'update'],
          );
        }

        if (config.isDefault) {
          await txn.update(
            _table,
            {'is_default': 0, 'updated_at': now},
            where: 'is_default = ?',
            whereArgs: [1],
          );
          await txn.update(
            _table,
            {'is_default': 1, 'updated_at': now},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      });

      try {
        await _syncKey(
          id: id,
          endpoint: LlmProviderConfig.normalizeApiUrl(config.apiUrl),
          apiKey: config.apiKey.trim(),
          oldRow: oldRow,
        );
      } catch (e) {
        await _compensateSave(
          db: db,
          id: id,
          oldRow: oldRow,
          oldDefaults: oldDefaults,
          oldKey: oldKey,
          oldBinding: oldBinding,
        );
        rethrow;
      }
      return id;
    });
  }

  @override
  Future<void> delete(int id) {
    return guard('llm_config.delete', () async {
      final db = await database;
      await db.delete(_table, where: 'id = ?', whereArgs: [id]);
      await _keyStore.delete(id);
      LoggerService.instance.i(
        '删除 LLM 供应商: id=$id',
        category: LogCategory.database,
        tags: ['llm_provider', 'delete'],
      );
    });
  }

  @override
  Future<void> setDefault(int id) {
    return guard('llm_config.setDefault', () async {
      final db = await database;
      final now = DateTime.now().millisecondsSinceEpoch;
      await db.transaction((txn) async {
        final target = await txn.query(
          _table,
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (target.isEmpty) {
          throw StateError('LLM 供应商不存在或已被删除');
        }
        await txn.update(
          _table,
          {'is_default': 0, 'updated_at': now},
          where: 'is_default = ?',
          whereArgs: [1],
        );
        await txn.update(
          _table,
          {'is_default': 1, 'updated_at': now},
          where: 'id = ?',
          whereArgs: [id],
        );
      });
      LoggerService.instance.i(
        '切换当前 LLM 供应商: id=$id',
        category: LogCategory.database,
        tags: ['llm_provider', 'set_default'],
      );
    });
  }

  @override
  Future<int> getNextSortOrder() {
    return guard('llm_config.getNextSortOrder', () async {
      final db = await database;
      final result =
          await db.rawQuery('SELECT MAX(sort_order) as max_sort FROM $_table');
      final maxSort = result.first['max_sort'] as int? ?? -1;
      return maxSort + 1;
    });
  }

  Future<Map<String, dynamic>?> _rowById(DatabaseExecutor db, int id) async {
    final rows = await db.query(
      _table,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// 历史数据可能存在多个 default；保留 id 最小的一条，结果确定。
  Future<void> _normalizeDefaults(DatabaseExecutor db) async {
    final rows = await db.query(
      _table,
      columns: ['id'],
      where: 'is_default = ?',
      whereArgs: [1],
      orderBy: 'id ASC',
    );
    for (final row in rows.skip(1)) {
      await db.update(
        _table,
        {'is_default': 0},
        where: 'id = ?',
        whereArgs: [row['id']],
      );
    }
  }

  Future<void> _syncKey({
    required int id,
    required String endpoint,
    required String apiKey,
    required Map<String, dynamic>? oldRow,
  }) async {
    if (apiKey.isNotEmpty) {
      await _keyStore.write(id, apiKey);
      await _writeBinding(id, endpoint);
      return;
    }

    final existingKey = await _readKeyStrict(id);
    if (existingKey == null || existingKey.isEmpty) return;
    final binding = await _readBinding(id);
    final sameEndpoint = oldRow != null &&
        LlmProviderConfig.normalizeApiUrl('${oldRow['api_url']}') == endpoint;
    if (sameEndpoint && (binding == null || binding == endpoint)) {
      if (binding == null) {
        await _writeBinding(id, endpoint);
      }
      return;
    }

    // 地址变了或绑定冲突：旧 Key 绝不能继续用于新 endpoint。
    await _keyStore.delete(id);
  }

  Future<void> _compensateSave({
    required Database db,
    required int id,
    required Map<String, dynamic>? oldRow,
    required List<Map<String, dynamic>> oldDefaults,
    required String? oldKey,
    required String? oldBinding,
  }) async {
    try {
      await db.transaction((txn) async {
        if (oldRow == null) {
          await txn.delete(_table, where: 'id = ?', whereArgs: [id]);
        } else {
          await txn.update(
            _table,
            oldRow,
            where: 'id = ?',
            whereArgs: [id],
          );
        }
        await txn.update(_table, {'is_default': 0},
            where: 'is_default = ?', whereArgs: [1]);
        for (final row in oldDefaults) {
          await txn.update(
            _table,
            {'is_default': 1},
            where: 'id = ?',
            whereArgs: [row['id']],
          );
        }
      });
      if (oldKey == null || oldKey.isEmpty) {
        await _keyStore.delete(id);
      } else {
        await _keyStore.write(id, oldKey);
        if (oldBinding != null) {
          await _writeBinding(id, oldBinding);
        } else {
          await _deleteBinding(id);
        }
      }
    } catch (e) {
      LoggerService.instance.e(
        'LLM 供应商保存补偿失败: id=$id error=$e',
        category: LogCategory.database,
        tags: ['llm_provider', 'save_compensation_failed'],
      );
      rethrow;
    }
  }

  /// 行 → 模型：从安全存储取 Key；发现历史明文 Key 时迁移。
  Future<LlmProviderConfig> _hydrate(Map<String, dynamic> row) async {
    final id = row['id'] as int;
    final endpoint = LlmProviderConfig.normalizeApiUrl('${row['api_url']}');
    var key = await _readKeyStrict(id);
    final binding = await _readBinding(id);
    if (key != null && key.isNotEmpty) {
      if (binding == null) {
        // 旧版本没有 binding：仅在正常读取时补建。恢复流程会在替换数据库前
        // 先为旧 Key 补建，避免恢复后把旧 Key 错绑到新 endpoint。
        await _writeBinding(id, endpoint);
      } else if (binding != endpoint) {
        key = '';
      }
    }

    final legacyKey = (row['api_key'] as String?)?.trim() ?? '';
    if (legacyKey.isNotEmpty) {
      try {
        await _keyStore.write(id, legacyKey);
        await _writeBinding(id, endpoint);
        key = legacyKey;
        // 清理旧列必须独立于“安全存储是否已有值”：上次若 write 成功、
        // update 失败，下次仍要重试清空，不能把明文 Key 永久留在主库。
        final db = await database;
        await db.update(
          _table,
          {'api_key': ''},
          where: 'id = ?',
          whereArgs: [id],
        );
        LoggerService.instance.i(
          '历史 LLM API Key 已迁移到安全存储 (id=$id)',
          category: LogCategory.database,
          tags: ['llm_provider', 'legacy_key_migrated'],
        );
      } catch (e) {
        LoggerService.instance.w(
          '历史 LLM API Key 迁移失败 (id=$id): $e',
          category: LogCategory.database,
          tags: ['llm_provider', 'legacy_key_migrate_failed'],
        );
      }
    }
    return LlmProviderConfig.fromMap(row, apiKey: key ?? '');
  }
}
