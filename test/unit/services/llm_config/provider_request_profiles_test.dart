/// 供应商请求画像单测
///
/// 锁定按 URL 识别的画像匹配契约：
/// - OpenCode Go 端点（/zen/go）→ 注入 x-opencode-session 会话头
/// - OpenCode 按量端点（/zen/v1）与普通供应商 → 无画像（不加额外头）
/// - 画像值容错：空 URL / 非法 URL → 不匹配、不抛异常
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/models/llm_provider_config.dart';
import 'package:novel_app/services/llm_config/provider_request_profiles.dart';

LlmProviderConfig _config(String apiUrl) {
  final now = DateTime.now();
  return LlmProviderConfig(
    name: 'test',
    apiUrl: apiUrl,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('profileFor', () {
    test('OpenCode Go 端点 → opencode-go 画像', () {
      final profile = profileFor(_config('https://opencode.ai/zen/go/v1'));
      expect(profile?.id, 'opencode-go');
    });

    test('OpenCode Go 端点带尾斜杠 / 误粘 chat/completions 仍识别', () {
      expect(
        profileFor(_config('https://opencode.ai/zen/go/v1/'))?.id,
        'opencode-go',
      );
      expect(
        profileFor(
            _config('https://opencode.ai/zen/go/v1/chat/completions'))?.id,
        'opencode-go',
      );
    });

    test('OpenCode 按量端点（/zen/v1）→ 无画像', () {
      expect(profileFor(_config('https://opencode.ai/zen/v1')), isNull);
    });

    test('普通供应商 → 无画像', () {
      expect(profileFor(_config('https://api.deepseek.com/v1')), isNull);
      expect(profileFor(_config('https://api.openai.com/v1')), isNull);
    });

    test('空 URL / 非法 URL → 无画像且不抛异常', () {
      expect(profileFor(_config('')), isNull);
      expect(profileFor(_config('not a url')), isNull);
    });

    test('opencode-go 画像 extraHeaders：会话头按传入 sessionId 生成', () {
      final profile = profileFor(_config('https://opencode.ai/zen/go/v1'))!;
      final headers = profile.extraHeaders('session-abc');
      expect(headers, {'x-opencode-session': 'session-abc'});
      // 不同会话 → 不同值（每会话一个稳定 id）
      expect(profile.extraHeaders('session-xyz')['x-opencode-session'],
          'session-xyz');
    });

    test('host 判定收窄：仅 opencode.ai 域名命中', () {
      // 仿冒域名不命中
      expect(
        profileFor(_config('https://opencode.ai.evil.example.com/zen/go/v1')),
        isNull,
      );
    });
  });
}
