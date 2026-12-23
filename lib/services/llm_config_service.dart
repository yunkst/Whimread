/// LLM Provider 构建服务（直连供应商模式）
///
/// 所有 AI 调用路径（AI Agent / 子 Agent / 章节改写工具）统一通过
/// [buildActiveProvider] 获取 LLM 通道：按用户配置的供应商（当前生效的那条，
/// 无 default 时取第一条）直接请求其 OpenAI 兼容端点，API Key 来自本机
/// 安全存储，不经过任何中转服务器。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers/database_providers.dart';
import '../models/llm_provider_config.dart';
import '../services/dsl_engine/llm_provider.dart' as llm;
import 'ai/ai_service_factory.dart';
import 'llm_config/provider_request_profiles.dart';
import 'logger_service.dart';

class LlmConfigService {
  final Ref _ref;

  /// 未配置任何供应商时的统一提示（AgentErrorEvent / 工具结果共用）
  static const String unavailableMessage = '尚未配置 AI 供应商，请到「设置 → AI 供应商」添加';

  /// 已配置但缺少 API Key 时的提示
  static const String missingKeyMessage = '当前 AI 供应商缺少 API Key，请到「设置 → AI 供应商」填写';

  LlmConfigService(this._ref);

  /// 构建当前生效的 LLM Provider，并附带失败原因。
  ///
  /// 返回 `provider == null` 时 `error` 给出面向用户的中文原因
  /// （未配置 / 缺 Key / 地址无效）。
  Future<({llm.LlmProvider? provider, String? error})>
      buildActiveProviderResult(String scenarioId) async {
    final repo = _ref.read(llmConfigRepositoryProvider);
    LlmProviderConfig? config;
    try {
      config = await repo.getDefault();
      if (config == null) {
        final all = await repo.getAll();
        if (all.isNotEmpty) config = all.first;
      }
    } catch (e, st) {
      LoggerService.instance.w(
        '读取 AI 供应商配置失败: $e',
        stackTrace: st.toString(),
        category: LogCategory.ai,
        tags: ['llm_provider', 'config_read_failed'],
      );
      return (provider: null, error: '读取 AI 供应商配置失败，请重试');
    }
    if (config == null) {
      return (provider: null, error: unavailableMessage);
    }
    final baseUrl = LlmProviderConfig.normalizeApiUrl(config.apiUrl);
    if (baseUrl.isEmpty || !LlmProviderConfig.isAllowedBaseUrl(baseUrl)) {
      return (provider: null, error: '当前 AI 供应商的 API 地址无效或不安全（需 https），请到「设置 → AI 供应商」修改');
    }
    final apiKey = config.apiKey.trim();
    if (apiKey.isEmpty) {
      return (provider: null, error: missingKeyMessage);
    }
    LoggerService.instance.d(
      '构建直连 LLM Provider: provider=${config.name} model=${config.model} '
      'scenario=$scenarioId',
      category: LogCategory.ai,
      tags: ['llm_provider', 'build', scenarioId],
    );
    // 供应商请求画像：OpenCode Go 等网关的特例头在此归口注入
    // （OpenCode Go 强制 x-opencode-session，缺失 → HTTP 400；
    // 无画像的供应商不加任何额外头）。[scenarioId] 即会话 id，
    // 同一会话内稳定，满足「每会话一个 id」的要求。
    final profile = profileFor(config);
    final provider = AiServiceFactory.buildLlmProvider(
      llm.LlmConfig(
        baseUrl: baseUrl,
        apiKey: apiKey,
        defaultModel: config.model.trim(),
        extraHeaders:
            profile?.extraHeaders(scenarioId),
      ),
    );
    return (provider: provider, error: null);
  }

  /// 构建当前生效的 [llm.LlmProvider]；未配置 / 缺 Key 返回 null。
  Future<llm.LlmProvider?> buildActiveProvider(String scenarioId) async {
    return (await buildActiveProviderResult(scenarioId)).provider;
  }
}
