/// 供应商请求画像（Provider Request Profile）
///
/// 「OpenAI 兼容」大契约之下，不同供应商/套餐仍存在小差异：
/// OpenCode Go 网关要求会话头 `x-opencode-session`（缺失 → HTTP 400）、
/// 拒绝通用 SDK UA 的流量画像，等等。本文件是这些差异的**唯一归口**：
/// 按供应商配置的 URL 自动识别画像，返回该供应商的请求定制
/// （额外头等），由 `LlmConfigService` 组装 LlmConfig 时注入
/// `extraHeaders`。
///
/// 设计取舍（2026-12-20）：
/// - **按 URL 识别，不做 DB 迁移 / UI 选择器**——识别依据就是用户填的
///   Base URL（预设填好后自动生效），零用户负担；
/// - **不做协议翻译**：Anthropic 原生协议、Azure 专用路径等超出
///   「OpenAI 兼容」契约的供应商明确不支持，不在此适配；
/// - 新增供应商怪癖 = 在 [kProviderRequestProfiles] 加一个条目 + 一个测试。
library;

import '../logger_service.dart';
import '../../models/llm_provider_config.dart';

class ProviderRequestProfile {
  /// 画像 id（日志/测试用）
  final String id;

  /// 该画像是否适用于此供应商配置（按 URL 等 config 特征判断）
  final bool Function(LlmProviderConfig config) matches;

  /// 每请求额外头。[sessionId] 是当前会话的稳定 id（OpenCode Go 要求
  /// 「每会话一个稳定 id」用于路由与 prompt 缓存）。
  final Map<String, String> Function(String sessionId) extraHeaders;

  const ProviderRequestProfile({
    required this.id,
    required this.matches,
    required this.extraHeaders,
  });
}

/// OpenCode Go 订阅网关画像
///
/// 端点 `https://opencode.ai/zen/go/v1`：
/// - 强制 `x-opencode-session`（缺失 → HTTP 400 MissingSessionID）；
/// - 拒绝通用 SDK UA（User-Agent 已在传输层统一为 Whimread，此处不重复）；
/// - 仅套餐内模型可用（glm-5.3 / deepseek-v4.1-flash / qwen3.8-flash 等，
///   claude/gpt 系不在套餐内，2026-12-20 实测）。
bool _matchesOpenCodeGo(LlmProviderConfig config) {
  final normalized = LlmProviderConfig.normalizeApiUrl(config.apiUrl);
  if (normalized.isEmpty) return false;
  try {
    final uri = Uri.parse(normalized);
    if (!uri.host.endsWith('opencode.ai')) return false;
    return uri.path.contains('/zen/go');
  } catch (_) {
    return false;
  }
}

// 闭包不可 const，注册表用 final
final List<ProviderRequestProfile> kProviderRequestProfiles = [
  ProviderRequestProfile(
    id: 'opencode-go',
    matches: _matchesOpenCodeGo,
    extraHeaders: (sessionId) => {'x-opencode-session': sessionId},
  ),
];

/// 返回适用于 [config] 的画像；无匹配返回 null（标准 OpenAI 兼容行为，
/// 不加任何额外头）。
ProviderRequestProfile? profileFor(LlmProviderConfig config) {
  for (final profile in kProviderRequestProfiles) {
    try {
      if (profile.matches(config)) return profile;
    } catch (e) {
      // 单个画像匹配异常不阻塞其余画像
      LoggerService.instance.w(
        '供应商画像匹配异常: profile=${profile.id} - $e',
        category: LogCategory.ai,
        tags: const ['llm_provider', 'profile', 'match_failed'],
      );
    }
  }
  return null;
}
