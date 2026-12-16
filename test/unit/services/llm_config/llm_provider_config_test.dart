/// LlmProviderConfig 模型单测
///
/// 验证:
/// - normalizeApiUrl：裁空白 / 去尾斜杠 / 剥离误粘的 /chat/completions
/// - toMap 恒写空 api_key（真 Key 只走安全存储）
/// - fromMap 读取字段与默认值
/// - hostLabel 展示主机名
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/models/llm_provider_config.dart';

void main() {
  group('normalizeApiUrl', () {
    test('裁剪空白与末尾斜杠', () {
      expect(LlmProviderConfig.normalizeApiUrl('  https://api.deepseek.com/v1/  '),
          'https://api.deepseek.com/v1');
      expect(LlmProviderConfig.normalizeApiUrl('https://api.deepseek.com/v1//'),
          'https://api.deepseek.com/v1');
    });

    test('误粘完整 chat/completions 端点 → 仅保留 Base URL', () {
      expect(
        LlmProviderConfig.normalizeApiUrl(
            'https://api.deepseek.com/v1/chat/completions'),
        'https://api.deepseek.com/v1',
      );
      expect(
        LlmProviderConfig.normalizeApiUrl(
            'https://api.openai.com/v1/chat/completions/'),
        'https://api.openai.com/v1',
      );
    });

    test('大小写不敏感剥离后缀', () {
      expect(
        LlmProviderConfig.normalizeApiUrl(
            'https://x.com/v1/Chat/Completions'),
        'https://x.com/v1',
      );
    });

    test('空串 / 纯空白 → 空串', () {
      expect(LlmProviderConfig.normalizeApiUrl(''), '');
      expect(LlmProviderConfig.normalizeApiUrl('   '), '');
    });
  });

  group('toMap', () {
    test('恒写空 api_key，不泄漏 Key 到 SQLite', () {
      final config = LlmProviderConfig(
        id: 3,
        name: 'DeepSeek',
        apiUrl: 'https://api.deepseek.com/v1',
        apiKey: 'sk-secret',
        model: 'deepseek-chat',
        isDefault: true,
        sortOrder: 2,
        createdAt: DateTime.fromMillisecondsSinceEpoch(1000),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(2000),
      );
      final map = config.toMap();
      expect(map['api_key'], '');
      expect(map['name'], 'DeepSeek');
      expect(map['api_url'], 'https://api.deepseek.com/v1');
      expect(map['model'], 'deepseek-chat');
      expect(map['is_default'], 1);
      expect(map['sort_order'], 2);
      expect(map['created_at'], 1000);
      expect(map['updated_at'], 2000);
      expect(map.containsKey('id'), isTrue);
    });

    test('id 为 null 时 toMap 不包含 id 键（INSERT 自增）', () {
      final config = LlmProviderConfig(
        name: 'X',
        apiUrl: 'https://x.com/v1',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      expect(config.toMap().containsKey('id'), isFalse);
    });
  });

  group('fromMap', () {
    test('apiKey 由参数注入（表里永远是空串）', () {
      final config = LlmProviderConfig.fromMap({
        'id': 1,
        'name': 'OpenAI',
        'api_url': 'https://api.openai.com/v1',
        'api_key': '',
        'model': 'gpt-4o-mini',
        'is_default': 1,
        'sort_order': 0,
        'created_at': 1000,
        'updated_at': 2000,
      }, apiKey: 'sk-from-store');
      expect(config.id, 1);
      expect(config.name, 'OpenAI');
      expect(config.apiKey, 'sk-from-store');
      expect(config.model, 'gpt-4o-mini');
      expect(config.isDefault, isTrue);
      expect(config.sortOrder, 0);
    });

    test('is_default=0 为 false', () {
      final config = LlmProviderConfig.fromMap({
        'id': 2,
        'name': 'N',
        'api_url': 'u',
        'model': 'm',
        'is_default': 0,
      });
      expect(config.isDefault, isFalse);
    });
  });

  group('hostLabel', () {
    test('返回主机名', () {
      final config = LlmProviderConfig(
        name: 'DeepSeek',
        apiUrl: 'https://api.deepseek.com/v1',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      expect(config.hostLabel, 'api.deepseek.com');
    });

    test('非法 URL 退回规范化字符串', () {
      final config = LlmProviderConfig(
        name: 'Bad',
        apiUrl: 'not a url',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      expect(config.hostLabel, 'not a url');
    });
  });
}
