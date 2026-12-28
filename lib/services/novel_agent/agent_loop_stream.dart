/// AgentLoop LLM 流式响应消费器
///
/// 负责单轮 LLM 流式调用的订阅、超时、取消行为、逐 chunk 事件发射与
/// 累积结果写入。行为从 agent_loop.dart 的 `_consumeLlmStream` 原样拆出，
/// 控制流与事件顺序保持不变。
library;

import 'dart:async';

import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/utils/cancellation_token.dart';

import '../dsl_engine/llm_provider.dart';
import 'agent_event.dart';
import 'agent_loop_config.dart';
import 'agent_scenario.dart';

/// 消费单轮 LLM 流式响应的协作者。
class AgentLoopStreamConsumer {
  final LlmProvider _llm;
  final AgentScenario _scenario;
  final AgentLoopConfig _config;
  final void Function(int promptTokens) _onPromptTokens;

  AgentLoopStreamConsumer({
    required LlmProvider llm,
    required AgentScenario scenario,
    required AgentLoopConfig config,
    required void Function(int promptTokens) onPromptTokens,
  })  : _llm = llm,
        _scenario = scenario,
        _config = config,
        _onPromptTokens = onPromptTokens;

  /// 调用 LLM 并消费本轮流式响应：订阅 + 逐 chunk emit + 分类累积。
  ///
  /// chunk 直接累积进调用方持有的 [streamingResult]（就地写入）——流中途
  /// 失败时 catch 仍能读到已流出的 partial。返回
  /// `(contentChunkCount, streamFinishReason)`。
  ///
  /// - 流式超时：超过 [AgentLoopConfig.llmStreamTimeout] 无事件到达 →
  ///   TimeoutException（由外层 run 的 catch 判定为瞬态网络错误触发轮级重试）
  /// - cancelBehavior=immediate 时注册取消监听：cancel 即刻 cancel
  ///   subscription 秒级退出（子 Agent）；graceful（默认/主 Agent）保持
  ///   "本轮输出完再停"语义。处理逻辑与原 await for 完全等价。
  /// - reasoning delta 仅 emit UI（文字游戏"GM 思考"开关），不入
  ///   streamingResult、不影响历史与压缩；usage 被动消费经回调上报（下一轮
  ///   压缩判定的真实 token 依据）。
  Future<(int, String?)> consume({
    required StreamingResult streamingResult,
    required List<ChatMessage> messages,
    required int round,
    required void Function(AgentEvent) emit,
    required CancellationToken? cancellationToken,
    bool includeTools = true,
  }) async {
    final toolsCount = includeTools ? _scenario.tools.length : 0;
    LoggerService.instance.d(
        '调用 LLM (round $round, $toolsCount 个工具, 流式, scenario=${_scenario.id})',
        category: LogCategory.ai,
        tags: ['agent', 'llm', 'request']);

    int contentChunkCount = 0;
    String? streamFinishReason;

    // 流式超时：无事件到达 → TimeoutException → catch 判瞬态重试
    final streamTimeout = _config.llmStreamTimeout;
    final streamSource = _llm
        .chatStreamWithTools(
      messages: messages,
      tools: includeTools ? _scenario.tools : null,
      toolChoice: 'auto',
    )
        .timeout(
      streamTimeout,
      onTimeout: (EventSink<LlmStreamChunk> sink) {
        sink.addError(TimeoutException(
          'LLM 流式响应超过 ${streamTimeout.inMinutes} 分钟无事件',
          streamTimeout,
        ));
        sink.close();
      },
    );

    // 显式 subscription + Completer 消费流式响应（原任务 20/21）。
    final streamCompleter = Completer<void>();
    late final StreamSubscription<LlmStreamChunk> streamSub;
    void Function()? unregisterCancel;

    void completeStream() {
      if (!streamCompleter.isCompleted) {
        streamCompleter.complete();
      }
    }

    streamSub = streamSource.listen(
      (chunk) {
        // 实时 emit 思维链增量 → 仅 UI 展示；不入累积结果
        if (chunk.isReasoning) {
          emit(ReasoningDeltaEvent(chunk.reasoningChunk!));
        }
        // 实时 emit 文本增量 → UI 流式展示
        if (chunk.isContent) {
          contentChunkCount++;
          // 累积 content chunk：fullContent 供 assistant 消息入栈与
          // RetryEvent.emittedChars 使用。缺失会导致 LLM 上下文丢失
          // 本轮文本（v1.7.3 起遗留 bug，连带 isAbnormalEmpty 误判）。
          streamingResult.contentChunks.add(chunk.contentChunk!);
          emit(TextDeltaEvent(chunk.contentChunk!));
        }
        // 累积 tool_calls delta
        if (chunk.isToolCallDelta) {
          streamingResult.toolCallDeltas.addAll(chunk.toolCallDeltas);
        }
        // 记录 finish_reason
        if (chunk.isFinished) {
          streamFinishReason = chunk.finishReason;
        }
        // 被动消费 usage：网关在末帧附带 prompt/completion tokens
        final usage = chunk.usage;
        if (usage != null && usage.promptTokens != null) {
          _onPromptTokens(usage.promptTokens!);
        }
      },
      onError: (e, s) {
        unregisterCancel?.call();
        if (!streamCompleter.isCompleted) {
          streamCompleter.completeError(e, s);
        }
      },
      onDone: () {
        unregisterCancel?.call();
        completeStream();
      },
    );

    if (_config.cancelBehavior == AgentLoopCancelBehavior.immediate) {
      unregisterCancel = cancellationToken?.register(() {
        if (!streamCompleter.isCompleted) {
          streamSub.cancel();
          completeStream();
        }
      });
    }

    try {
      await streamCompleter.future;
    } finally {
      unregisterCancel?.call();
    }

    return (contentChunkCount, streamFinishReason);
  }
}
