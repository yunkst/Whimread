/// LlmProvidersNotifier 状态管理单测
///
/// 验证供应商 CRUD + 当前生效切换 + 模型步进选择 + 复制：
/// - load 填充列表、active 取 isDefault 否则第一条
/// - save 首次自动设当前；makeActive 强制切当前
/// - setActive 切换；delete 删除当前时自动让位
/// - selectModel 一步完成「设当前 + 改模型」
/// - duplicate 复制一份副本（不抢当前）
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:novel_app/core/database/database_connection.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/core/providers/llm_providers_provider.dart';
import 'package:novel_app/models/llm_provider_config.dart';
import 'package:novel_app/services/llm_config/provider_key_store.dart';
import 'package:novel_app/services/llm_config/provider_models_cache_store.dart';

import '../../helpers/test_database_setup.dart' as test_db;

class _MemoryKeyStore implements ProviderKeyStore {
  final Map<int, String> store = {};

  @override
  Future<String?> read(int id) async => store[id];

  @override
  Future<void> write(int id, String key) async => store[id] = key;

  @override
  Future<void> delete(int id) async => store.remove(id);
}

/// 内存模型缓存 store（隔离 SharedPreferences）
class _MemoryModelsCacheStore implements ProviderModelsCacheStore {
  final Map<int, ProviderModelsCacheEntry> entries = {};

  @override
  Future<Map<int, ProviderModelsCacheEntry>> readAll() async =>
      Map.of(entries);

  @override
  Future<void> write(int providerId, ProviderModelsCacheEntry entry) async {
    entries[providerId] = entry;
  }

  @override
  Future<void> remove(int providerId) async => entries.remove(providerId);

  @override
  Future<void> clear() async => entries.clear();
}

LlmProviderConfig _config({
  String name = 'DeepSeek',
  String apiUrl = 'https://api.deepseek.com/v1',
  String apiKey = 'sk-1',
  String model = 'deepseek-chat',
  bool isDefault = false,
  int sortOrder = 0,
}) {
  final now = DateTime.now();
  return LlmProviderConfig(
    name: name,
    apiUrl: apiUrl,
    apiKey: apiKey,
    model: model,
    isDefault: isDefault,
    sortOrder: sortOrder,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  late ProviderContainer container;
  late _MemoryKeyStore keyStore;

  setUp(() async {
    keyStore = _MemoryKeyStore();
    final db = await test_db.TestDatabaseSetup.createInMemoryDatabase();
    container = ProviderContainer(overrides: [
      databaseConnectionProvider
          .overrideWithValue(DatabaseConnection.forTesting(db)),
      llmProviderKeyStoreProvider.overrideWithValue(keyStore),
      providerModelsCacheStoreProvider.overrideWithValue(_MemoryModelsCacheStore()),
    ]);
    addTearDown(container.dispose);
  });

  test('load 空库 → loaded=true / hasAny=false / active=null', () async {
    await container.read(llmProvidersProvider.notifier).load();
    final state = container.read(llmProvidersProvider);
    expect(state.loaded, isTrue);
    expect(state.hasAny, isFalse);
    expect(state.active, isNull);
  });

  test('save 第一条自动设为当前', () async {
    final notifier = container.read(llmProvidersProvider.notifier);
    await notifier.load();
    final id = await notifier.save(_config(name: 'A'));

    expect(id, isNotNull);
    final state = container.read(llmProvidersProvider);
    expect(state.active?.name, 'A');
    expect(state.active?.isDefault, isTrue);
  });

  test('save 第二条 makeActive=true → 当前切换', () async {
    final notifier = container.read(llmProvidersProvider.notifier);
    await notifier.load();
    await notifier.save(_config(name: 'A'));
    await notifier.save(_config(name: 'B'), makeActive: true);

    expect(container.read(llmProvidersProvider).active?.name, 'B');
    expect(container.read(llmProvidersProvider).providers.length, 2);
  });

  test('setActive 切换当前供应商', () async {
    final notifier = container.read(llmProvidersProvider.notifier);
    await notifier.load();
    final a = await notifier.save(_config(name: 'A'));
    final b = await notifier.save(_config(name: 'B'));

    expect(await notifier.setActive(a!), isTrue);
    expect(container.read(llmProvidersProvider).active?.id, a);
    expect(container.read(llmProvidersProvider).active?.id == b, isFalse);
  });

  test('delete 当前供应商 → 自动让位给剩余第一条', () async {
    final notifier = container.read(llmProvidersProvider.notifier);
    await notifier.load();
    final a = await notifier.save(_config(name: 'A'));
    await notifier.save(_config(name: 'B'));

    await notifier.delete(a!);

    final state = container.read(llmProvidersProvider);
    expect(state.providers.length, 1);
    expect(state.active?.name, 'B');
    expect(state.active?.isDefault, isTrue);
  });

  test('selectModel：一步设为当前 + 改模型', () async {
    final notifier = container.read(llmProvidersProvider.notifier);
    await notifier.load();
    await notifier.save(_config(name: 'A', model: 'm-a'));
    final b = await notifier.save(_config(name: 'B', model: 'm-b'));

    final ok = await notifier.selectModel(b!, 'm-b2');

    expect(ok, isTrue);
    final state = container.read(llmProvidersProvider);
    expect(state.active?.id, b);
    expect(state.active?.model, 'm-b2');
  });

  test('duplicate 复制一份副本（不带当前标记）', () async {
    final notifier = container.read(llmProvidersProvider.notifier);
    await notifier.load();
    final a = await notifier.save(_config(name: 'A'));

    final dupId = await notifier.duplicate(a!);

    expect(dupId, isNotNull);
    final state = container.read(llmProvidersProvider);
    expect(state.providers.length, 2);
    final dup = state.providers.firstWhere((p) => p.id == dupId);
    expect(dup.name, 'A 副本');
    expect(dup.isDefault, isFalse);
    expect(state.active?.name, 'A');
  });
}
