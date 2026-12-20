/// ProviderModelsNotifier 长期缓存策略单测
///
/// 缓存契约（2026-12-20 起）：
/// - 模型列表**长期缓存**：`refreshAll(force: false)` 只拉**没有任何缓存
///   条目**的供应商（新增首拉一次）；已有缓存（成功/失败都算）一律跳过
/// - `force: true`（抽屉 ↻ 显式刷新）无视缓存全部重拉
/// - 失败结果同样入缓存，显式刷新前不自动重试
/// - 缓存持久化到 [ProviderModelsCacheStore]，跨 notifier 实例（重启）有效
/// - 删除供应商时同步清缓存（内存 + 持久层）
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/database/database_connection.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/core/providers/llm_providers_provider.dart';
import 'package:novel_app/models/llm_provider_config.dart';
import 'package:novel_app/services/llm_config/provider_key_store.dart';
import 'package:novel_app/services/llm_config/provider_model_discovery.dart';
import 'package:novel_app/services/llm_config/provider_models_cache_store.dart';

import '../../helpers/test_database_setup.dart' as test_db;

/// 内存 KeyStore
class _MemoryKeyStore implements ProviderKeyStore {
  final Map<int, String> store = {};

  @override
  Future<String?> read(int id) async => store[id];

  @override
  Future<void> write(int id, String key) async => store[id] = key;

  @override
  Future<void> delete(int id) async => store.remove(id);
}

/// 内存缓存 store（替代 SharedPreferences）
class _MemoryCacheStore implements ProviderModelsCacheStore {
  final Map<int, ProviderModelsCacheEntry> entries = {};
  int writeCalls = 0;
  int removeCalls = 0;

  @override
  Future<Map<int, ProviderModelsCacheEntry>> readAll() async =>
      Map.of(entries);

  @override
  Future<void> write(int providerId, ProviderModelsCacheEntry entry) async {
    writeCalls++;
    entries[providerId] = entry;
  }

  @override
  Future<void> remove(int providerId) async {
    removeCalls++;
    entries.remove(providerId);
  }

  @override
  Future<void> clear() async => entries.clear();
}

/// 假模型发现：记录调用次数，可编程失败
class _CountingDiscovery extends ProviderModelDiscovery {
  _CountingDiscovery(this.modelsByHost);

  /// baseUrl → 返回模型列表；条目缺失视为失败
  final Map<String, List<String>> modelsByHost;
  final calls = <String>[];

  @override
  Future<ModelDiscoveryResult> fetchModels({
    required String baseUrl,
    required String apiKey,
  }) async {
    calls.add(baseUrl);
    final models = modelsByHost[baseUrl];
    if (models == null) {
      return ModelDiscoveryResult.failure(
        '该供应商不支持查询模型列表（HTTP 404），请手动输入模型 ID',
        statusCode: 404,
      );
    }
    return ModelDiscoveryResult(models: models);
  }
}

ProviderContainer _container(
  _MemoryCacheStore store,
  _CountingDiscovery discovery,
) {
  return ProviderContainer(overrides: [
    providerModelsCacheStoreProvider.overrideWithValue(store),
    providerModelDiscoveryProvider.overrideWithValue(discovery),
  ]);
}

LlmProviderConfig _provider(int id, String name) {
  final now = DateTime.now();
  return LlmProviderConfig(
    id: id,
    name: name,
    apiUrl: 'https://$name.example.com/v1',
    apiKey: 'sk-test',
    model: '',
    sortOrder: id,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MemoryCacheStore cacheStore;
  late _CountingDiscovery discovery;
  late ProviderContainer container;

  setUp(() {
    cacheStore = _MemoryCacheStore();
    discovery = _CountingDiscovery({
      'https://a.example.com/v1': ['a-model-1', 'a-model-2'],
      'https://b.example.com/v1': ['b-model-1'],
    });
    container = _container(cacheStore, discovery);
    addTearDown(container.dispose);
  });

  final testProviders = [_provider(1, 'a'), _provider(2, 'b')];

  test('无缓存 → refreshAll 自动拉全部供应商并落盘', () async {
    final notifier = container.read(providerModelsProvider.notifier);
    await notifier.refreshAll(testProviders);

    expect(discovery.calls, hasLength(2));
    final state = container.read(providerModelsProvider);
    expect(state.modelsFor(1), ['a-model-1', 'a-model-2']);
    expect(state.modelsFor(2), ['b-model-1']);
    expect(cacheStore.entries[1]?.models, ['a-model-1', 'a-model-2']);
    expect(cacheStore.entries[2]?.models, ['b-model-1']);
    expect(state.hasCacheEntry(1), isTrue);
    expect(state.hasCacheEntry(2), isTrue);
  });

  test('已有缓存 → refreshAll(force:false) 跳过，不重拉', () async {
    final notifier = container.read(providerModelsProvider.notifier);
    await notifier.refreshAll(testProviders);
    expect(discovery.calls, hasLength(2));

    await notifier.refreshAll(testProviders);
    expect(discovery.calls, hasLength(2), reason: '长期缓存：不自动更新');
  });

  test('force=true（抽屉 ↻）→ 无视缓存全部重拉', () async {
    final notifier = container.read(providerModelsProvider.notifier);
    await notifier.refreshAll(testProviders);
    expect(discovery.calls, hasLength(2));

    await notifier.refreshAll(testProviders, force: true);
    expect(discovery.calls, hasLength(4), reason: '显式刷新强制重拉');
  });

  test('部分缓存：只拉缺失的供应商', () async {
    final notifier = container.read(providerModelsProvider.notifier);
    // 预置供应商 1 的缓存
    await cacheStore.write(1, ProviderModelsCacheEntry(
      models: ['cached-model'],
      fetchedAt: DateTime.now(),
    ));
    await notifier.refreshAll(testProviders);

    expect(discovery.calls, ['https://b.example.com/v1'],
        reason: '供应商 1 有缓存跳过，只自动拉无缓存的供应商 2');
    expect(container.read(providerModelsProvider).modelsFor(1), ['cached-model']);
  });

  test('失败结果入缓存：失败供应商显式刷新前不自动重试', () async {
    discovery.modelsByHost.remove('https://b.example.com/v1'); // b 拉取必失败
    final notifier = container.read(providerModelsProvider.notifier);
    await notifier.refreshAll(testProviders);

    final state = container.read(providerModelsProvider);
    expect(state.modelsFor(1), isNotEmpty);
    expect(state.errorFor(2), contains('不支持查询模型列表'));

    final callsAfterFirst = discovery.calls.length;
    await notifier.refreshAll(testProviders);
    expect(discovery.calls.length, callsAfterFirst,
        reason: '失败也入缓存，不自动重试');

    await notifier.refreshAll(testProviders, force: true);
    expect(discovery.calls.length, greaterThan(callsAfterFirst),
        reason: '显式刷新重试失败供应商');
  });

  test('持久化：新 notifier 实例（重启场景）从 store 恢复缓存，不触网', () async {
    final notifier = container.read(providerModelsProvider.notifier);
    await notifier.refreshAll(testProviders);
    final callsAfterFirst = discovery.calls.length;

    // 模拟重启：新 container + 同一 store，但 discovery 换成"必失败"探针
    final probe = _CountingDiscovery({});
    final container2 = _container(cacheStore, probe);
    addTearDown(container2.dispose);

    await container2.read(providerModelsProvider.notifier).refreshAll(testProviders);
    expect(probe.calls, isEmpty, reason: '缓存已持久化，重启后不重新拉取');
    expect(container2.read(providerModelsProvider).modelsFor(1),
        ['a-model-1', 'a-model-2']);
    expect(discovery.calls.length, callsAfterFirst,
        reason: '原 discovery 不应被再次调用');
  });

  test('removeProvider：内存与持久层同步清除', () async {
    final notifier = container.read(providerModelsProvider.notifier);
    await notifier.refreshAll(testProviders);
    expect(cacheStore.entries.containsKey(1), isTrue);

    await notifier.removeProvider(1);

    expect(container.read(providerModelsProvider).hasCacheEntry(1), isFalse);
    expect(cacheStore.entries.containsKey(1), isFalse);
    expect(cacheStore.removeCalls, 1);
  });

  test('LlmProvidersNotifier.delete 供应商 → 模型缓存同步清除', () async {
    final db = await test_db.TestDatabaseSetup.createInMemoryDatabase();
    final keyStore = _MemoryKeyStore();
    final fullContainer = ProviderContainer(overrides: [
      databaseConnectionProvider
          .overrideWithValue(DatabaseConnection.forTesting(db)),
      llmProviderKeyStoreProvider.overrideWithValue(keyStore),
      providerModelsCacheStoreProvider.overrideWithValue(cacheStore),
      providerModelDiscoveryProvider.overrideWithValue(discovery),
    ]);
    addTearDown(fullContainer.dispose);

    final notifier = fullContainer.read(llmProvidersProvider.notifier);
    await notifier.load();
    final now = DateTime.now();
    final id = await notifier.save(LlmProviderConfig(
      name: 'a',
      apiUrl: 'https://a.example.com/v1',
      apiKey: 'sk-test',
      createdAt: now,
      updatedAt: now,
    ));
    await fullContainer
        .read(providerModelsProvider.notifier)
        .refreshAll([_provider(id!, 'a')]);
    expect(cacheStore.entries.containsKey(id), isTrue);

    await notifier.delete(id);
    expect(cacheStore.entries.containsKey(id), isFalse,
        reason: '删除供应商应同步清模型缓存');
  });
}
