/// Agent 循环配置与取消行为
///
/// 从 agent_loop.dart 拆出的配置模型；由 agent_loop.dart 门面重新导出，
/// 外部 `import 'agent_loop.dart'` 保持完全兼容。
library;

import 'package:novel_app/utils/retry_helper.dart' show RetryPolicy;

import 'context_compactor.dart';

/// Agent 循环取消行为
///
/// - [graceful]：默认。收到 cancel 后不中断底层 LLM stream，等本轮输出完
///   再停止（主 Agent 现有行为，保留 check-point B 语义）。
/// - [immediate]：cancel 时立即 cancel stream subscription，中断底层 LLM 连接，
///   子 Agent 秒级退出。不会等待本轮输出完。
enum AgentLoopCancelBehavior {
  graceful,
  immediate,
}

/// Agent 循环配置
class AgentLoopConfig {
  final int maxRounds;

  /// 给 LLM 的工具结果最大字符数（截断阈值）
  ///
  /// 默认 50000 字符 ≈ 12.5K tokens，覆盖单章正文（通常 3000-8000 字）。
  /// 实际截断逻辑委托给 ToolResultFormatter。LLM 始终拿到合法 JSON。
  final int toolResultMaxChars;

  /// 上下文压缩配置（默认启用）
  final CompactorConfig compaction;

  /// 单轮 LLM 流式调用总耗时上限
  ///
  /// 流式响应无事件到达此上限即触发 [TimeoutException]，
  /// 由 [isTransientNetworkError] 判定为瞬态错误，触发 round 重试。
  /// 默认 5min，覆盖单章正文生成（3000-8000 字约 30s-2min）。
  final Duration llmStreamTimeout;

  /// 单轮内网络错误最大重试次数
  ///
  /// 仅当异常是瞬态网络错误（[isTransientNetworkError] 返回 true）时触发；
  /// JSON 解析失败、空响应等逻辑错误不重试，立即终止。
  /// 重试计数与外层 round 独立：成功后 [roundRetryCount] 重置。
  final int networkRetryPerRound;

  /// 重试退避策略（可注入用于测试）。
  ///
  /// 回合层退避复用 [RetryPolicy]（与传输层 [withRetry] 同一退避算法），
  /// 含 jitter + Retry-After 感知，避免两套退避漂移。
  /// 默认 [RetryPolicy] 与传输层行为一致（maxDelay=60s, initialDelay=500ms,
  /// multiplier=2.0, jitterFactor=0.25）。
  final RetryPolicy retryPolicy;

  /// 收到取消信号后的行为（主 Agent 默认 gentle，子 Agent 传 immediate）。
  final AgentLoopCancelBehavior cancelBehavior;

  const AgentLoopConfig({
    this.maxRounds = 50,
    this.toolResultMaxChars = 50000,
    this.compaction = const CompactorConfig(),
    this.llmStreamTimeout = const Duration(minutes: 5),
    this.networkRetryPerRound = 2,
    this.retryPolicy = const RetryPolicy(),
    this.cancelBehavior = AgentLoopCancelBehavior.graceful,
  });
}
