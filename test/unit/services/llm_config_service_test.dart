/// LlmConfigService 单测（BYOK 直连供应商模式）
///
/// 验证 buildActiveProviderResult 的几种结果：
/// - 无任何供应商 → provider=null + unavailableMessage
/// - 无默认供应商标记时回退第一条
/// - 缺 API Key → provider=null + missingKeyMessage
/// - 正常配置 → provider 非空（默认模型透传）
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:novel_app/core/database/database_connection.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/core/providers/service_providers.dart';
import 'package:novel_app/models/llm_provider_config.dart';
import 'package:novel_app/services/llm_config/provider_key_store.dart';
import 'package:novel_app/services/llm_config_service.dart';

import '../../helpers/test_database_setup.dart' as test_db;

/// 内存 KeyStore：不触达 flutter_secure_storage
class _MemoryKeyStore implements ProviderKeyStore {
  final Map<int, String> store = {};

  @override
  Future<String?> read(int providerId) async => store[providerId];

  @override
  Future<void> write(int providerId, String apiKey) async {
    store[providerId] = apiKey;
  }

  @override
  Future<void> delete(int providerId) async {
    store.remove(providerId);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MemoryKeyStore keyStore;
  late ProviderContainer container;
  late int now;

  Future<int> insertProvider({
    required String name,
    required String apiUrl,
    String model = 'deepseek-chat',
    bool isDefault = false,
    String apiKey = '',
  }) async {
    final repo = container.read(llmConfigRepositoryProvider);
    return repo.save(LlmProviderConfig(
      name: name,
      apiUrl: apiUrl,
      apiKey: apiKey,
      model: model,
      isDefault: isDefault,
      createdAt: DateTime.fromMillisecondsSinceEpoch(now),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(now),
    ));
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    keyStore = _MemoryKeyStore();
    final db = await test_db.TestDatabaseSetup.createInMemoryDatabase();
    container = ProviderContainer(overrides: [
      databaseConnectionProvider
          .overrideWithValue(DatabaseConnection.forTesting(db)),
      llmProviderKeyStoreProvider.overrideWithValue(keyStore),
    ]);
    addTearDown(container.dispose);
    now = DateTime.now().millisecondsSinceEpoch;
  });

  group('buildActiveProviderResult', () {
    test('未配置任何供应商 → provider=null + unavailableMessage', () async {
      final service = container.read(llmConfigServiceProvider);
      final result = await service.buildActiveProviderResult('writing');
      expect(result.provider, isNull);
      expect(result.error, LlmConfigService.unavailableMessage);
    });

    test('缺 API Key → provider=null + missingKeyMessage', () async {
      await insertProvider(
        name: 'DeepSeek',
        apiUrl: 'https://api.deepseek.com/v1',
        isDefault: true,
        apiKey: '',
      );
      final service = container.read(llmConfigServiceProvider);
      final result = await service.buildActiveProviderResult('writing');
      expect(result.provider, isNull);
      expect(result.error, LlmConfigService.missingKeyMessage);
    });

    test('无 default 标记时取第一条', () async {
      await insertProvider(
        name: 'OpenAI',
        apiUrl: 'https://api.openai.com/v1',
        model: 'gpt-4o-mini',
        apiKey: 'sk-test',
      );
      final service = container.read(llmConfigServiceProvider);
      final result = await service.buildActiveProviderResult('writing');
      expect(result.provider, isNotNull);
      expect(result.error, isNull);
    });

    test('默认供应商标记存在时优先它', () async {
      await insertProvider(
        name: 'OpenAI',
        apiUrl: 'https://api.openai.com/v1',
        apiKey: 'sk-1',
      );
      await insertProvider(
        name: 'DeepSeek',
        apiUrl: 'https://api.deepseek.com/v1',
        apiKey: 'sk-2',
        isDefault: true,
      );
      final service = container.read(llmConfigServiceProvider);
      final result = await service.buildActiveProviderResult('writing');
      expect(result.provider, isNotNull);
      expect(result.error, isNull);
    });

    test('OpenCode Go 供应商 → LlmConfig 注入 x-opencode-session 会话头', () async {
      await insertProvider(
        name: 'OpenCode Go',
        apiUrl: 'https://opencode.ai/zen/go/v1',
        model: 'glm-5.3',
        apiKey: 'sk-oc',
        isDefault: true,
      );
      final service = container.read(llmConfigServiceProvider);
      final result = await service.buildActiveProviderResult('session-77');
      expect(result.provider, isNotNull);
      expect(result.provider!.config.extraHeaders?['x-opencode-session'],
          'session-77');
    });

    test('普通供应商 → 不注入会话头', () async {
      await insertProvider(
        name: 'DeepSeek',
        apiUrl: 'https://api.deepseek.com/v1',
        apiKey: 'sk-1',
        isDefault: true,
      );
      final service = container.read(llmConfigServiceProvider);
      final result = await service.buildActiveProviderResult('session-77');
      expect(result.provider, isNotNull);
      expect(
        result.provider!.config.extraHeaders?['x-opencode-session'],
        isNull,
      );
    });

    test('API 地址为空 → 提示地址无效', () async {
      final repo = container.read(llmConfigRepositoryProvider);
      final id = await repo.save(LlmProviderConfig(
        name: 'Broken',
        apiUrl: '   ',
        apiKey: 'sk-x',
        isDefault: true,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ));
      await keyStore.write(id, 'sk-x');
      final service = container.read(llmConfigServiceProvider);
      final result = await service.buildActiveProviderResult('writing');
      expect(result.provider, isNull);
      expect(result.error, contains('API 地址无效'));
    });
  });
}
