/// 常见 OpenAI 兼容供应商预设（添加表单的输入助手，不改变协议）。
library;

class ProviderPreset {
  final String name;
  final String baseUrl;

  /// 建议的默认模型（仅预填，可改）。
  final String suggestedModel;
  final String emoji;

  const ProviderPreset({
    required this.name,
    required this.baseUrl,
    required this.suggestedModel,
    required this.emoji,
  });
}

const List<ProviderPreset> kProviderPresets = [
  ProviderPreset(
    name: 'DeepSeek',
    baseUrl: 'https://api.deepseek.com/v1',
    suggestedModel: 'deepseek-chat',
    emoji: '🐋',
  ),
  ProviderPreset(
    name: 'OpenAI',
    baseUrl: 'https://api.openai.com/v1',
    suggestedModel: 'gpt-4o-mini',
    emoji: '⚡',
  ),
  ProviderPreset(
    name: '硅基流动',
    baseUrl: 'https://api.siliconflow.cn/v1',
    suggestedModel: 'Qwen/Qwen2.5-72B-Instruct',
    emoji: '🔷',
  ),
  ProviderPreset(
    name: 'OpenRouter',
    baseUrl: 'https://openrouter.ai/api/v1',
    suggestedModel: 'anthropic/claude-3.5-sonnet',
    emoji: '🌐',
  ),
  ProviderPreset(
    name: '通义千问',
    baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    suggestedModel: 'qwen-plus',
    emoji: '☁️',
  ),
  ProviderPreset(
    name: 'Kimi（月之暗面）',
    baseUrl: 'https://api.moonshot.cn/v1',
    suggestedModel: 'moonshot-v1-8k',
    emoji: '🌙',
  ),
  ProviderPreset(
    name: '智谱 GLM',
    baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
    suggestedModel: 'glm-4-flash',
    emoji: '🧠',
  ),
  ProviderPreset(
    name: 'OpenCode',
    baseUrl: 'https://opencode.ai/zen/v1',
    suggestedModel: 'claude-haiku-4-5',
    emoji: '🌀',
  ),
  // OpenCode Go 订阅套餐端点（要求 x-opencode-session 头，App 自动携带；
  // 仅 Go 套餐包含的模型可用：glm-5.3 / deepseek-v4.1-flash / qwen3.8-flash
  // 已实测，claude/gpt 系不在套餐内，2026-12-20 实测）
  ProviderPreset(
    name: 'OpenCode Go',
    baseUrl: 'https://opencode.ai/zen/go/v1',
    suggestedModel: 'glm-5.3',
    emoji: '🏁',
  ),
];
