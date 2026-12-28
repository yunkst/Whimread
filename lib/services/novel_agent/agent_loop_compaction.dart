/// AgentLoop 上下文压缩协调器
///
/// 负责每轮 LLM 调用前的压缩判定、压缩执行与 CompactionEvent 发射，
/// 并持有真实 promptTokens / finish_reason=length 强制压缩状态。
/// 行为从 agent_loop.dart 的 `_maybeCompact` 及流消费侧 usage/finish_reason
/// 回写原样拆出：控制流、日志与事件顺序保持不变。
library;

import 'package:novel_app/services/logger_service.dart';

import '../dsl_engine/llm_provider.dart';
import 'agent_event.dart';
import 'context_compactor.dart';

/// 上下文压缩协调器（每轮 LLM 调用前检查一次）。
class AgentLoopCompactionCoordinator {
  final CompactorConfig _config;
  final ContextCompactor _compactor;
  final String _scenarioId;

  /// 最近一次 LLM 响应携带的 usage.prompt_tokens（网关支持时才有值）。
  ///
  /// 作为下一轮压缩判定的真实 token 依据（被动消费：不主动发
  /// `stream_options`，兼容不支持的网关；DeepSeek 等默认在末帧带 usage）。
  int? _lastPromptTokens;

  /// finish_reason=length 后置位：下一轮 LLM 调用前强制压缩（绕过阈值）。
  ///
  /// length 说明输出被截断，上下文压力是常见诱因之一；主动压缩一轮缓解。
  /// 压缩后（或确认无可压缩内容）清位，避免每轮重复强制压缩。
  bool _forceCompaction = false;

  AgentLoopCompactionCoordinator({
    required CompactorConfig config,
    required String scenarioId,
  })  : _config = config,
        _compactor = ContextCompactor(config: config),
        _scenarioId = scenarioId;

  /// 被动消费上一轮 LLM 响应的真实 promptTokens（供下一轮压缩判定）。
  void recordPromptTokens(int promptTokens) {
    _lastPromptTokens = promptTokens;
  }

  /// finish_reason=length 后请求下一轮强制压缩（绕过阈值）。
  void requestForceCompaction() {
    _forceCompaction = true;
  }

  /// 上下文压缩检查（每轮 LLM 调用前，就地改写 [messages]）。
  ///
  /// 防止 messages 无限增长导致超出 LLM 上下文窗口。触发条件：字符阈值 /
  /// 启发式 token 阈值（无 usage 时的 fallback）/ 真实 promptTokens 超限
  /// （上一轮 LLM usage，最准）/ finish_reason=length 强制。无可压缩内容
  /// （如首轮即 length：无老消息可丢）时不 apply 不 emit，避免插入
  /// "丢弃 0 条"的空压缩提示污染上下文与 DB marker。
  void maybeCompact(
    List<ChatMessage> messages,
    String systemPrompt,
    void Function(AgentEvent) emit,
  ) {
    final forced = _forceCompaction;
    if (!forced &&
        !_compactor.needsCompaction(messages,
            realPromptTokens: _lastPromptTokens)) {
      return;
    }
    final triggerDesc = forced
        ? 'finish_reason=length 强制'
        : (_lastPromptTokens != null
            ? '真实 promptTokens=$_lastPromptTokens'
            : '超过阈值 (${_config.maxContextChars} 字符 / '
                '${_config.maxContextTokens} tokens)');
    LoggerService.instance.w(
      '触发上下文压缩: 消息总量 ${messages.length} 条，$triggerDesc',
      category: LogCategory.ai,
      tags: ['agent', 'compaction', 'triggered', _scenarioId],
    );
    final result = _compactor.compact(
      messages: messages,
      systemPrompt: systemPrompt,
    );
    if (result.droppedMessageCount == 0 && result.rewrittenContent.isEmpty) {
      LoggerService.instance.w(
        '压缩无内容可丢弃，跳过 (messages=${messages.length}, '
        'chars=${result.originalChars}, scenario=$_scenarioId)',
        category: LogCategory.ai,
        tags: ['agent', 'compaction', 'skipped', _scenarioId],
      );
    } else {
      messages
        ..clear()
        ..addAll(result.messages);
      emit(CompactionEvent(
        removedChars: result.removedChars,
        originalChars: result.originalChars,
        compactedChars: result.compactedChars,
        keptMessageCount: result.keptMessageCount,
        droppedMessageCount: result.droppedMessageCount,
        droppedAgentFromIndex: result.droppedAgentFromIndex,
        compactionNote: result.compactionNote ?? '',
        rewrittenContent: result.rewrittenContent,
      ));
    }
    _forceCompaction = false;
    // 压缩后旧 usage 已不代表当前上下文；等待下一轮 LLM 返回新 usage，
    // 否则会用上一轮超限值每轮重复触发压缩。
    _lastPromptTokens = null;
  }
}
