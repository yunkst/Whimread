/// LlmConfigRepository 单测
///
/// 验证 llm_configs 表 + 安全存储分离：
/// - 新增/查询/更新/删除 CRUD
/// - API Key 只写安全存储，表 api_key 列恒空
/// - 历史明文 api_key 行读取时自动迁移并清空
/// - setDefault 互斥（事务）
/// - getNextSortOrder 递增
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:novel_app/core/database/database_connection.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/models/llm_provider_config.dart';
import 'package:novel_app/services/llm_config/provider_key_store.dart';

import '../../helpers/test_database_setup.dart' as test_db;

/// 内存 KeyStore
class _MemoryKeyStore implements ProviderKeyStore, ProviderKeyBindingStore {
  final Map<int, String> store = {};
  final Map<int, String> bindings = {};
  bool failNextWrite = false;

  @override
  Future<String?> read(int id) async => store[id];

  @override
  Future<String?> readStrict(int id) async => store[id];

  @override
  Future<String?> readEndpointBinding(int id) async => bindings[id];

  @override
  Future<void> writeEndpointBinding(int id, String endpoint) async {
    bindings[id] = endpoint;
  }

  @override
  Future<void> deleteEndpointBinding(int id) async {
    bindings.remove(id);
  }

  @override
  Future<void> write(int id, String key) async {
    if (failNextWrite) {
      failNextWrite = false;
      throw StateError('secure storage failed');
    }
    store[id] = key;
  }

  @override
  Future<void> delete(int id) async {
    store.remove(id);
    bindings.remove(id);
  }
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
    ]);
    addTearDown(container.dispose);
  });

  test('save 新增 → Key 进安全存储，表 api_key 列为空', () async {
    final repo = container.read(llmConfigRepositoryProvider);
    final id = await repo.save(_config(apiKey: 'sk-secret'));

    expect(keyStore.store[id], 'sk-secret');

    // 查表确认 api_key 列没有明文
    final db = container.read(databaseConnectionProvider);
    final rows = await (await db.database)
        .query('llm_configs', where: 'id = ?', whereArgs: [id]);
    expect(rows.single['api_key'], '');

    final loaded = await repo.getById(id);
    expect(loaded?.apiKey, 'sk-secret');
  });

  test('save 编辑时 apiKey 留空 → 保留旧 Key', () async {
    final repo = container.read(llmConfigRepositoryProvider);
    final id = await repo.save(_config(apiKey: 'sk-old'));

    final existing = await repo.getById(id);
    await repo.save(existing!.copyWith(apiKey: '', name: 'Renamed'));

    expect(keyStore.store[id], 'sk-old', reason: '空 key 不应清掉旧 Key');
    expect((await repo.getById(id))?.name, 'Renamed');
  });

  test('save 编辑时传入新 Key → 覆盖', () async {
    final repo = container.read(llmConfigRepositoryProvider);
    final id = await repo.save(_config(apiKey: 'sk-old'));
    final existing = await repo.getById(id);
    await repo.save(existing!.copyWith(apiKey: 'sk-new'));
    expect(keyStore.store[id], 'sk-new');
  });

  test('delete 同时删除记录与安全存储 Key', () async {
    final repo = container.read(llmConfigRepositoryProvider);
    final id = await repo.save(_config(apiKey: 'sk-x'));
    await repo.delete(id);

    expect(await repo.getById(id), isNull);
    expect(keyStore.store.containsKey(id), isFalse);
  });

  test('getDefault 只返回 is_default=1 那条', () async {
    final repo = container.read(llmConfigRepositoryProvider);
    await repo.save(_config(name: 'A', isDefault: true));
    await repo.save(_config(name: 'B'));

    expect((await repo.getDefault())?.name, 'A');
  });

  test('getAll 按 sort_order, id 排序', () async {
    final repo = container.read(llmConfigRepositoryProvider);
    await repo.save(_config(name: 'B', sortOrder: 2));
    await repo.save(_config(name: 'A', sortOrder: 0));
    final list = await repo.getAll();
    expect(list.map((e) => e.name).toList(), ['A', 'B']);
  });

  test('setDefault 互斥：只有一条 is_default=1', () async {
    final repo = container.read(llmConfigRepositoryProvider);
    final a = await repo.save(_config(name: 'A', isDefault: true));
    final b = await repo.save(_config(name: 'B'));

    await repo.setDefault(b);

    final list = await repo.getAll();
    expect(list.where((e) => e.isDefault).length, 1);
    expect(list.firstWhere((e) => e.isDefault).id, b);
    expect(list.firstWhere((e) => e.id == a).isDefault, isFalse);
  });

  test('getNextSortOrder 从 -1 起递增', () async {
    final repo = container.read(llmConfigRepositoryProvider);
    expect(await repo.getNextSortOrder(), 0);
    await repo.save(_config(sortOrder: 0));
    expect(await repo.getNextSortOrder(), 1);
    await repo.save(_config(sortOrder: 5));
    expect(await repo.getNextSortOrder(), 6);
  });

  test('历史明文 api_key 行 → 读取时迁移到安全存储并清空列', () async {
    // 直接插入一条带明文 api_key 的历史行
    final db = container.read(databaseConnectionProvider);
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = await (await db.database).insert('llm_configs', {
      'name': 'Legacy',
      'api_url': 'https://legacy.example.com/v1',
      'api_key': 'sk-legacy',
      'model': 'legacy-model',
      'is_default': 1,
      'sort_order': 0,
      'created_at': now,
      'updated_at': now,
    });

    final repo = container.read(llmConfigRepositoryProvider);
    final loaded = await repo.getById(id);

    expect(loaded?.apiKey, 'sk-legacy');
    expect(keyStore.store[id], 'sk-legacy');
    final rows = await (await db.database)
        .query('llm_configs', where: 'id = ?', whereArgs: [id]);
    expect(rows.single['api_key'], '', reason: '迁移后历史明文列应被清空');
  });

  test('save 默认供应商保持唯一，getDefault 结果确定', () async {
    final repo = container.read(llmConfigRepositoryProvider);
    final first = await repo.save(_config(name: 'A', isDefault: true));
    final second = await repo.save(_config(name: 'B', isDefault: true));

    final list = await repo.getAll();
    expect(
        list.where((item) => item.isDefault).map((item) => item.id), [second]);
    expect((await repo.getDefault())?.id, second);
    expect(list.firstWhere((item) => item.id == first).isDefault, isFalse);
  });

  test('setDefault 目标不存在时保留原默认供应商', () async {
    final repo = container.read(llmConfigRepositoryProvider);
    final id = await repo.save(_config(name: 'A', isDefault: true));

    await expectLater(repo.setDefault(999), throwsStateError);
    expect((await repo.getDefault())?.id, id);
  });

  test('endpoint 变化且未提供新 Key 时删除旧 Key，恢复后不会串用', () async {
    final repo = container.read(llmConfigRepositoryProvider);
    final id = await repo.save(_config(apiKey: 'sk-old'));
    final existing = await repo.getById(id);

    await repo.save(existing!.copyWith(
      apiUrl: 'https://other.example.com/v1',
      apiKey: '',
    ));

    expect(keyStore.store.containsKey(id), isFalse);
    expect((await repo.getById(id))?.apiKey, isEmpty);
  });

  test('Key 绑定与当前 endpoint 冲突时读取返回空 Key', () async {
    final repo = container.read(llmConfigRepositoryProvider);
    final id = await repo.save(_config(apiKey: 'sk-secret'));
    keyStore.bindings[id] = 'https://other.example.com/v1';

    expect((await repo.getById(id))?.apiKey, isEmpty);
  });

  test('安全存储写入失败时回滚数据库配置', () async {
    final repo = container.read(llmConfigRepositoryProvider);
    keyStore.failNextWrite = true;

    await expectLater(
      repo.save(_config(name: 'WillFail', apiKey: 'sk-new')),
      throwsStateError,
    );
    expect(await repo.getAll(), isEmpty);
  });
}
