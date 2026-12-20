/// Agent 模型选择抽屉测试（直连供应商 / BYOK 模式）
///
/// 锁定抽屉行为：
/// - 按供应商分组渲染模型列表（含当前选中打勾）
/// - 点选模型 = 切换当前供应商 + 设置模型（一步到位）
/// - 无供应商时显示配置引导空态
///
/// 注意：widget 测试的 fake async 区里 sqflite ffi 的真实 isolate 回调不会完成，
/// 所以这里注入内存版 [ILlmConfigRepository]（同步 Future），不走真库。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/interfaces/repositories/i_llm_config_repository.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/core/providers/llm_providers_provider.dart';
import 'package:novel_app/models/llm_provider_config.dart';
import 'package:novel_app/services/llm_config/provider_model_discovery.dart';
import 'package:novel_app/services/llm_config/provider_models_cache_store.dart';
import 'package:novel_app/widgets/agent_chat/model_picker_sheet.dart';

/// 内存仓库：不触达 SQLite / 安全存储
class _MemoryRepo implements ILlmConfigRepository {
  final List<LlmProviderConfig> rows = [];
  int _nextId = 1;

  @override
  Future<List<LlmProviderConfig>> getAll() async =>
      List.of(rows)..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

  @override
  Future<LlmProviderConfig?> getById(int id) async {
    for (final r in rows) {
      if (r.id == id) return r;
    }
    return null;
  }

  @override
  Future<LlmProviderConfig?> getDefault() async {
    for (final r in rows) {
      if (r.isDefault) return r;
    }
    return null;
  }

  @override
  Future<int> save(LlmProviderConfig config) async {
    final id = config.id ?? _nextId++;
    final idx = rows.indexWhere((r) => r.id == id);
    if (idx >= 0) {
      rows[idx] = config.copyWith(id: id);
      return id;
    }
    rows.add(config.copyWith(id: id));
    return id;
  }

  @override
  Future<void> delete(int id) async {
    rows.removeWhere((r) => r.id == id);
  }

  @override
  Future<void> setDefault(int id) async {
    for (var i = 0; i < rows.length; i++) {
      rows[i] = rows[i].copyWith(isDefault: rows[i].id == id);
    }
  }

  @override
  Future<int> getNextSortOrder() async => rows.length;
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

/// 假模型发现：返回预置模型列表，不触网
class _FakeDiscovery extends ProviderModelDiscovery {
  _FakeDiscovery(this.models);

  final List<String> models;

  @override
  Future<ModelDiscoveryResult> fetchModels({
    required String baseUrl,
    required String apiKey,
  }) async =>
      ModelDiscoveryResult(models: models);
}

Future<({ProviderContainer container, _MemoryRepo repo})> _pumpSheet(
  WidgetTester tester, {
  List<String> models = const [],
  List<LlmProviderConfig> seed = const [],
}) async {
  final repo = _MemoryRepo();
  for (final s in seed) {
    await repo.save(s);
  }
  final container = ProviderContainer(overrides: [
    llmConfigRepositoryProvider.overrideWithValue(repo),
    providerModelDiscoveryProvider.overrideWithValue(_FakeDiscovery(models)),
    providerModelsCacheStoreProvider.overrideWithValue(_MemoryModelsCacheStore()),
  ]);
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: Scaffold(body: AgentModelPickerSheet()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (container: container, repo: repo);
}

LlmProviderConfig _seedConfig({
  String name = 'DeepSeek',
  String model = 'deepseek-chat',
  bool isDefault = true,
  int sortOrder = 0,
}) {
  final now = DateTime.now();
  return LlmProviderConfig(
    name: name,
    apiUrl: 'https://api.deepseek.com/v1',
    apiKey: 'sk-test',
    model: model,
    isDefault: isDefault,
    sortOrder: sortOrder,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  testWidgets('无供应商 → 配置引导空态', (tester) async {
    await _pumpSheet(tester);

    expect(find.text('还没有配置 AI 供应商'), findsOneWidget);
    expect(find.text('配置 AI 供应商'), findsOneWidget);
  });

  testWidgets('渲染供应商分组 + 当前模型打勾', (tester) async {
    await _pumpSheet(
      tester,
      models: ['deepseek-chat', 'deepseek-reasoner'],
      seed: [_seedConfig()],
    );

    expect(find.text('选择模型'), findsOneWidget);
    expect(find.text('DeepSeek'), findsOneWidget);
    expect(find.text('deepseek-chat'), findsOneWidget);
    expect(find.text('deepseek-reasoner'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget,
        reason: '当前模型应被打勾');
  });

  testWidgets('点选模型 → 切换为当前供应商并关闭抽屉', (tester) async {
    final ctx = await _pumpSheet(
      tester,
      models: ['deepseek-chat', 'deepseek-reasoner'],
      seed: [_seedConfig()],
    );

    await tester.tap(find.text('deepseek-reasoner'));
    await tester.pumpAndSettle();

    // 抽屉被 pop（若是根路由则保留自身，这里断言 provider 状态已切换）
    final active = ctx.container.read(llmProvidersProvider).active;
    expect(active?.model, 'deepseek-reasoner');
  });
}
