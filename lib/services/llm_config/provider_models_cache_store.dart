/// 供应商模型列表的长期缓存存储。
///
/// 缓存策略（2026-12-20 起）：模型列表**长期缓存、只在用户显式刷新时更新**
/// （模型抽屉 ↻ / 管理页「测试连接」）；无缓存的供应商（新增）首次打开抽屉
/// 时自动拉取一次。持久化到 SharedPreferences（单键 JSON），跨重启有效。
///
/// 失败结果同样入缓存：拉取失败的供应商在用户显式刷新前不自动重试，
/// 避免每次打开抽屉都打一遍注定失败的请求。
library;

import 'dart:convert';

import '../logger_service.dart';
import '../preferences_service.dart';

/// 单个供应商的缓存条目：模型列表（成功）或失败原因（二选一）。
class ProviderModelsCacheEntry {
  /// 成功拉取的模型列表；失败时为空。
  final List<String> models;

  /// 最近一次失败的面向用户文案；成功为 null。
  final String? error;

  final DateTime fetchedAt;

  const ProviderModelsCacheEntry({
    this.models = const [],
    this.error,
    required this.fetchedAt,
  });

  bool get isOk => error == null;

  Map<String, dynamic> toMap() => {
        'models': models,
        if (error != null) 'error': error,
        'fetchedAt': fetchedAt.millisecondsSinceEpoch,
      };

  static ProviderModelsCacheEntry fromMap(Map<String, dynamic> map) {
    final fetchedAtMs = (map['fetchedAt'] as int?) ?? 0;
    return ProviderModelsCacheEntry(
      models: ((map['models'] as List?) ?? const [])
          .whereType<String>()
          .toList(growable: false),
      error: map['error'] as String?,
      fetchedAt: DateTime.fromMillisecondsSinceEpoch(fetchedAtMs),
    );
  }
}

/// 缓存存储抽象（测试注入内存实现；生产走 SharedPreferences）。
abstract class ProviderModelsCacheStore {
  /// 读取全部缓存条目（providerId → entry）；存储不可用返回空 Map。
  Future<Map<int, ProviderModelsCacheEntry>> readAll();

  /// 写入 / 覆盖单个供应商的缓存条目。
  Future<void> write(int providerId, ProviderModelsCacheEntry entry);

  /// 删除单个供应商的缓存（供应商被删除时调用）。
  Future<void> remove(int providerId);

  /// 清空全部缓存。
  Future<void> clear();
}

/// SharedPreferences 实现：单键 JSON（`llm_provider_models_cache_v1`）。
///
/// 模型列表是低频更新的展示数据（OpenRouter 全量约 300 条 ≈ 十几 KB JSON），
/// 单键整存整取足够；读写失败一律吞掉（缓存丢失只影响一次展示，不值得
/// 让功能挂掉）。
class PreferencesProviderModelsCacheStore implements ProviderModelsCacheStore {
  static const String _key = 'llm_provider_models_cache_v1';

  @override
  Future<Map<int, ProviderModelsCacheEntry>> readAll() async {
    try {
      final raw = await PreferencesService.instance.getString(_key);
      if (raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final result = <int, ProviderModelsCacheEntry>{};
      decoded.forEach((key, value) {
        final id = int.tryParse(key.toString());
        if (id == null || value is! Map) return;
        result[id] = ProviderModelsCacheEntry.fromMap(
            Map<String, dynamic>.from(value));
      });
      return result;
    } catch (e) {
      LoggerService.instance.w(
        '读取模型列表缓存失败（忽略，按无缓存处理）: $e',
        category: LogCategory.ai,
        tags: const ['llm_provider', 'models_cache', 'read_failed'],
      );
      return {};
    }
  }

  @override
  Future<void> write(int providerId, ProviderModelsCacheEntry entry) async {
    try {
      final all = await readAll();
      all[providerId] = entry;
      await PreferencesService.instance.setString(
        _key,
        jsonEncode({
          for (final e in all.entries)
            e.key.toString(): e.value.toMap(),
        }),
      );
    } catch (e) {
      LoggerService.instance.w(
        '写入模型列表缓存失败（忽略）: providerId=$providerId - $e',
        category: LogCategory.ai,
        tags: const ['llm_provider', 'models_cache', 'write_failed'],
      );
    }
  }

  @override
  Future<void> remove(int providerId) async {
    try {
      final all = await readAll();
      if (!all.containsKey(providerId)) return;
      all.remove(providerId);
      await PreferencesService.instance.setString(
        _key,
        jsonEncode({
          for (final e in all.entries)
            e.key.toString(): e.value.toMap(),
        }),
      );
    } catch (e) {
      LoggerService.instance.w(
        '删除模型列表缓存失败（忽略）: providerId=$providerId - $e',
        category: LogCategory.ai,
        tags: const ['llm_provider', 'models_cache', 'remove_failed'],
      );
    }
  }

  @override
  Future<void> clear() async {
    try {
      await PreferencesService.instance.remove(_key);
    } catch (e) {
      LoggerService.instance.w(
        '清空模型列表缓存失败（忽略）: $e',
        category: LogCategory.ai,
        tags: const ['llm_provider', 'models_cache', 'clear_failed'],
      );
    }
  }
}
