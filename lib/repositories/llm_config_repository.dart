import '../../core/interfaces/repositories/i_llm_config_repository.dart';
import '../../models/llm_provider_config.dart';
import '../../services/llm_config/provider_key_store.dart';
import '../../services/logger_service.dart';
import 'base_repository.dart';

/// LLM 供应商配置仓库（直连模式）
///
/// - 名称 / 地址 / 模型 / 排序 / is_default 存 `llm_configs` 表（v29 起既有表）；
/// - API Key 只存 [ProviderKeyStore]（安全存储），表的 `api_key` 列恒为空；
///   若发现历史遗留行在表里留有明文 Key，读取时自动迁移到安全存储并清空该列。
class LlmConfigRepository extends BaseRepository
    implements ILlmConfigRepository {
  static const String _table = 'llm_configs';

  final ProviderKeyStore _keyStore;

  LlmConfigRepository({
    required super.dbConnection,
    required ProviderKeyStore keyStore,
  }) : _keyStore = keyStore;

  @override
  Future<List<LlmProviderConfig>> getAll() {
    return guard('llm_config.getAll', () async {
      final db = await database;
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
      final rows = await db.query(_table,
          where: 'is_default = ?', whereArgs: [1], limit: 1);
      if (rows.isEmpty) return null;
      return _hydrate(rows.first);
    });
  }

  @override
  Future<int> save(LlmProviderConfig config) {
    return guard('llm_config.save', () async {
      final db = await database;
      final now = DateTime.now().millisecondsSinceEpoch;

      final int id;
      if (config.id == null) {
        id = await db.insert(_table, {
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
        await db.update(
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
        LoggerService.instance.i(
          '更新 LLM 供应商: "${config.name}" (id=$id)',
          category: LogCategory.database,
          tags: ['llm_provider', 'update'],
        );
      }

      // 非空 Key 写入安全存储；为空（编辑时留空）保持旧 Key 不变
      final key = config.apiKey.trim();
      if (key.isNotEmpty) {
        await _keyStore.write(id, key);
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

  /// 行 → 模型：从安全存储取 Key；发现历史明文 Key 时迁移。
  Future<LlmProviderConfig> _hydrate(Map<String, dynamic> row) async {
    final id = row['id'] as int;
    var key = await _keyStore.read(id);
    final legacyKey = (row['api_key'] as String?)?.trim() ?? '';
    if (legacyKey.isNotEmpty) {
      try {
        if (key == null || key.isEmpty) {
          await _keyStore.write(id, legacyKey);
          key = legacyKey;
        }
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
