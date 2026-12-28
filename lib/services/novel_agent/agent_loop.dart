/// Agent ReAct 循环核心
///
/// Phase 2: 实现思考-行动循环，管理 LLM 对话和工具调用
/// 重构: 依赖 AgentScenario 抽象，支持多场景切换
///
/// 本文件为编排门面：`AgentLoop.run` 保留检查点 A/B/C 与轮次控制流，
/// 具体职责委托给同目录协作者：
/// - [AgentLoopStreamConsumer]（agent_loop_stream.dart）：LLM 流消费与事件发射
/// - [AgentLoopToolRunner]（agent_loop_tools.dart）：工具批次执行与结果格式化
/// - [AgentLoopCompactionCoordinator]（agent_loop_compaction.dart）：压缩协调
/// - [AgentLoopRetryCoordinator]（agent_loop_retry.dart）：回合级重试退避
/// - agent_loop_message_chain.dart：消息链截断/配对修复
///
/// ── 消息链四方同步（不变量，单点真理）──────────────────────────
/// 同一条消息链存在于四处，任何「改写消息链」的新功能必须同时维护：
/// 1. AgentLoop.run 的本地 `messages`（下一轮 LLM 上下文）——运行期唯一可写副本；
/// 2. ScenarioSession._pendingSegments（本回合待定稿段，事件流实时累积）；
/// 3. ScenarioSession._agentMessages（回合 finalize 时由 ② 汇总）；
/// 4. chat_messages 表（③ 落库）。
///
/// 规则：
/// - **① 的改写必须以事件通知 ②**（如【后悔重置】：truncateRetractableToolCalls
///   截断 ① + emit DraftDiscardedEvent 让 session 清 ②）——否则回合收尾时
///   ② 会把已改写的内容汇总写回 ③④，变更"复活"。
/// - 已 finalize 的 ③④ 不可被运行中变更回滚（持久化历史只增）；
///   玩家可见的回退走 rollbackToMessage（会话级 API，内存+DB 同步重写）。
/// - 当前已知会改写 ① 的分支：上下文压缩（CompactionEvent 同步 ③④）、
///   【后悔重置】、repairUnpairedToolResults。新增分支时先读上面的规则。
/// ──────────────────────────────────────────────────────────────
library;

import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/utils/cancellation_token.dart';
import 'package:novel_app/utils/retry_helper.dart'
    show NonRetryableHttpException, isTransientNetworkError;

import '../dsl_engine/llm_provider.dart';
import '../dsl_engine/retry_signals.dart';
import 'agent_event.dart';
import 'agent_loop_compaction.dart';
import 'agent_loop_config.dart';
import 'agent_loop_message_chain.dart';
import 'agent_loop_retry.dart';
import 'agent_loop_stream.dart';
import 'agent_loop_tools.dart';
import 'agent_scenario.dart';

export 'agent_loop_config.dart' show AgentLoopCancelBehavior, AgentLoopConfig;
export 'agent_loop_message_chain.dart'
    show kDiscardOutputToolName, truncateRetractableToolCalls;
export 'agent_loop_tools.dart' show ToolBatchResult;

/// Agent ReAct 循环
///
/// 管理 LLM 对话、工具调用、确认流程。
/// 通过 [AgentScenario] 抽象支持不同场景的工具集和 system prompt。
class AgentLoop {
  final LlmProvider _llm;
  final AgentScenario _scenario;
  final AgentLoopConfig _config;
  late final AgentLoopCompactionCoordinator _compaction;
  late final AgentLoopToolRunner _tools;
  late final AgentLoopStreamConsumer _streamConsumer;
  late final AgentLoopRetryCoordinator _retry;

  /// 本次 run 内是否已对"异常空响应"注入过 nudge。
  ///
  /// 整个 run 只 nudge 一次，防止 LLM 持续返回空内容导致死循环。
  bool _emptyResponseNudged = false;

  AgentLoop({
    required LlmProvider llm,
    required AgentScenario scenario,
    AgentLoopConfig? config,
  })  : _llm = llm,
        _scenario = scenario,
        _config = config ?? const AgentLoopConfig() {
    _compaction = AgentLoopCompactionCoordinator(
      config: _config.compaction,
      scenarioId: _scenario.id,
    );
    _tools = AgentLoopToolRunner(
      scenario: _scenario,
      config: _config,
    );
    _streamConsumer = AgentLoopStreamConsumer(
      llm: _llm,
      scenario: _scenario,
      config: _config,
      onPromptTokens: _compaction.recordPromptTokens,
    );
    _retry = AgentLoopRetryCoordinator(
      config: _config,
      scenarioId: _scenario.id,
    );
  }

  /// 运行 Agent 循环
  ///
  /// [initialMessages] 初始消息列表（不含 system prompt）
  /// [systemPrompt] 系统提示词
  /// [emit] 事件回调
  /// [cancellationToken] 取消令牌；触发取消后，当前这轮 LLM 输出完成，
  ///   但循环不再执行后续工具、不再进入下一轮（不中断底层 LLM HTTP）。
  /// [pendingInjections] 运行中补充消息源：每轮 LLM 调用前调用一次，
  ///   返回当前排队的 user 补充文本列表（可能为空）。loop 把它们 append 到
  ///   messages，让本轮 LLM 看到补充消息（不打断上一轮已在进行的 LLM 流）。
  ///   由 [NovelAgentService] 维护的 per-scenario 队列提供。null = 无注入能力（子 Agent）。
  /// [messageOwners] 可选对齐信息：长度 = [initialMessages] 的长度，
  ///   元素为对应 AgentMessage 在 UI 列表中的索引，-1 表示 system 消息不映射。
  ///   压缩时透传给 [ContextCompactor.compact]，用于反推被丢弃的 AgentMessage 区间，
  ///   通过 [CompactionEvent.droppedHermesRange] 通知 UI 同步裁剪。
  Future<void> run({
    required List<ChatMessage> initialMessages,
    required String systemPrompt,
    required void Function(AgentEvent event) emit,
    CancellationToken? cancellationToken,
    List<String> Function()? pendingInjections,
  }) async {
    final messages = <ChatMessage>[
      ChatMessage(role: 'system', content: systemPrompt),
      ...initialMessages,
    ];

    LoggerService.instance.i('Agent 循环开始 (scenario=${_scenario.id})',
        category: LogCategory.ai, tags: ['agent', 'loop_start', _scenario.id]);

    int round = 0;
    int roundRetryCount = 0;

    // 补充注入 drain（两个调用点共用）：每轮 LLM 调用前的轮顶，与终止工具
    // 命中后的终止前检查——后者若不 drain，玩家在回合期间的发言会随 run
    // 结束的 finally 清队而丢失。过滤空白、append messages；[logPrefix] 与
    // [extraTags] 区分日志签名（现场反馈排障靠它区分注入时机）。
    List<String> drainSupplementaryInjections(
      String logPrefix, {
      List<String> extraTags = const [],
    }) {
      final injected = (pendingInjections?.call() ?? const <String>[])
          .where((t) => t.trim().isNotEmpty)
          .toList();
      for (final text in injected) {
        messages.add(ChatMessage(role: 'user', content: text));
        LoggerService.instance.i(
          'Agent $logPrefix注入补充 user: ${text.length} 字 '
          '(round $round, scenario=${_scenario.id})',
          category: LogCategory.ai,
          tags: ['agent', 'loop', 'inject', ...extraTags, _scenario.id],
        );
      }
      return injected;
    }

    while (round < _config.maxRounds) {
      // 检查点 A：进入新一轮前（例如上一轮工具执行后被取消）
      if (cancellationToken?.isCancelled == true) {
        LoggerService.instance.i(
            'Agent 循环已取消，不再进入第 $round 轮 (scenario=${_scenario.id})',
            category: LogCategory.ai,
            tags: ['agent', 'loop', 'cancelled', _scenario.id]);
        emit(const AgentDoneEvent());
        return;
      }

      // 本轮流式累积结果：提升到 try 外声明，catch 块需要读取
      // fullContent.length（本轮已 emit 的 partial 字符数）以构造
      // RetryEvent.emittedChars，供 session/projector 精确截断。
      // 由 _streamConsumer.consume 一次性赋值（非 final：record 解构赋值需要）
      StreamingResult streamingResult = StreamingResult();
      String? streamFinishReason;
      int contentChunkCount = 0;

      try {
        LoggerService.instance.d('Agent 循环第 $round 轮 (${_scenario.id})',
            category: LogCategory.ai, tags: ['agent', 'loop', _scenario.id]);

        // 0a. 运行中补充消息注入（每轮 LLM 调用前 drain）
        //     用户在 agent 运行中追加的消息由 [NovelAgentService] 排队，
        //     此处拉取并 append 到 messages，让本轮 LLM 调用看到。
        //     不打断上一轮（drain 只在两 round 边界执行）；不 emit
        //     InjectedUserInputEvent（UI 计数已在 service.injectUserMessage 完成）。
        drainSupplementaryInjections('');

        // 0b. 上下文压缩检查（每轮 LLM 调用前）
        _compaction.maybeCompact(messages, systemPrompt, emit);

        // 1. 调用 LLM（流式 + 工具定义），逐 chunk 实时 emit 并累积。
        // streamingResult 由调用方持有传入：流中途失败（瞬态网络错误）时
        // catch 仍需读取 fullContent.length 构造 RetryEvent.emittedChars，
        // 让 session/projector 精确截断本轮已流出的 partial。
        (contentChunkCount, streamFinishReason) = await _streamConsumer.consume(
          streamingResult: streamingResult,
          messages: messages,
          round: round,
          emit: emit,
          cancellationToken: cancellationToken,
        );

        // 2. 流结束后聚合 tool_calls
        final toolCalls = streamingResult.buildToolCalls();
        final fullContent = streamingResult.fullContent;

        // 检查点 B：本轮 LLM 流式输出已完整 emit，若已取消则不再执行工具 / 进入下一轮
        // 满足"让 agent 输出完，但不继续下一个循环"的语义
        if (cancellationToken?.isCancelled == true) {
          LoggerService.instance.i(
              'Agent 循环已取消（本轮 LLM 输出完，跳过工具与下一轮，scenario=${_scenario.id}）',
              category: LogCategory.ai,
              tags: ['agent', 'loop', 'cancelled', _scenario.id]);
          emit(const AgentDoneEvent());
          return;
        }

        // 异常 finishReason（length 截断 / content_filter 审查）独立告警
        if (streamFinishReason == 'length' ||
            streamFinishReason == 'content_filter') {
          LoggerService.instance.w(
            'LLM finish_reason=$streamFinishReason (round $round, scenario=${_scenario.id})',
            category: LogCategory.ai,
            tags: [
              'agent',
              'llm',
              'finish_reason',
              streamFinishReason!,
              _scenario.id,
            ],
          );
          // length 强制下一轮压缩：上限触发说明上下文压力是常见诱因之一，
          // 主动压缩一轮缓解（无论是否达阈值）。content_filter 不触发（与上下文无关）。
          if (streamFinishReason == 'length') {
            _compaction.requestForceCompaction();
          }
        }

        // contentLength=0 但 finishReason 不是 tool_calls 时，说明 LLM 异常返回空内容，需要告警
        // contentLength=0 + finishReason=tool_calls 是正常的 ReAct 行为（LLM 决定调用工具）
        final isAbnormalEmpty = fullContent.isEmpty &&
            toolCalls.isEmpty &&
            streamFinishReason != 'tool_calls';
        final logMessage = 'LLM 流式响应 (round $round): '
            'contentChunks=$contentChunkCount, '
            'contentLength=${fullContent.length}, '
            'toolCalls=${toolCalls.length}, '
            'finishReason=$streamFinishReason';
        if (isAbnormalEmpty) {
          LoggerService.instance.w(
            '$logMessage [异常: 响应内容为空]',
            category: LogCategory.ai,
            tags: ['agent', 'llm', 'response', 'abnormal-empty', _scenario.id],
          );
        } else {
          LoggerService.instance.i(
            logMessage,
            category: LogCategory.ai,
            tags: ['agent', 'llm', 'response', _scenario.id],
          );
        }

        // 3. 无工具调用 → 先把本轮 assistant 消息入栈，再检查场景是否要注入提示
        if (toolCalls.isEmpty) {
          // 把本轮 assistant 消息加入 messages
          // （无 tool_calls 时后续不会自动加入，但 follow-up 注入后 LLM 需要看到上文）
          if (fullContent.isNotEmpty) {
            messages.add(ChatMessage(
              role: 'assistant',
              content: fullContent,
            ));
          }

          // 异常空响应（无内容 + 无工具 + finishReason 非 tool_calls）：
          // 注入一次 nudge 让 LLM 重试本轮，而非静默结束让用户困惑。
          // 整个 run 只 nudge 一次（防 LLM 持续返回空内容的死循环）；
          // 置于场景钩子之前——空响应时钩子的"漏步骤"提示文不对题。
          if (isAbnormalEmpty && !_emptyResponseNudged) {
            _emptyResponseNudged = true;
            messages.add(ChatMessage(
              role: 'user',
              content: '你上一轮返回了空内容。请继续完成当前任务，'
                  '直接输出内容或调用工具。',
            ));
            LoggerService.instance.w(
              'LLM 空响应，注入 nudge 重试 (round $round, scenario=${_scenario.id})',
              category: LogCategory.ai,
              tags: ['agent', 'loop', 'empty_response_nudge', _scenario.id],
            );
            roundRetryCount = 0;
            round++;
            continue;
          }

          // 场景注入钩子：允许场景在"即将结束"时追加一条 user 提示
          // 让 Agent 再尝试一轮（例如提示"已生成脚本但未保存，请调 save_script"）
          final injection = await _scenario.onNoToolCalls(messages);
          if (cancellationToken?.isCancelled == true) {
            emit(const AgentDoneEvent());
            return;
          }
          if (injection != null) {
            messages.add(ChatMessage(role: 'user', content: injection));
            emit(TextDeltaEvent('\n\n$injection\n\n'));
            LoggerService.instance.i(
              'Agent 循环注入场景提示 (round $round, scenario=${_scenario.id})，继续下一轮',
              category: LogCategory.ai,
              tags: ['agent', 'loop', 'injection', _scenario.id],
            );
            // 本轮已成功完成（无 tool_calls 注入场景提示）→ 先递增，再 continue
            roundRetryCount = 0;
            round++;
            continue; // 不结束，继续下一轮
          }

          emit(const AgentDoneEvent());
          RetrySignals.instance.clear();
          LoggerService.instance.i(
              'Agent 循环完成（无工具调用，共 $round 轮, scenario=${_scenario.id}）',
              category: LogCategory.ai,
              tags: ['agent', 'loop_end', _scenario.id]);
          return;
        }

        // 4. 注入 assistant 消息（含 tool_calls）
        messages.add(ChatMessage(
          role: 'assistant',
          content: fullContent.isNotEmpty ? fullContent : null,
          toolCalls: toolCalls,
        ));

        // 5. 执行工具调用（三种策略见 [AgentLoopToolRunner.executeRoundTools]）
        final batch = await _tools.executeRoundTools(
            toolCalls, messages, emit, cancellationToken);
        if (batch.cancelled || cancellationToken?.isCancelled == true) {
          emit(const AgentDoneEvent()); // 检查点 C：批次中途被取消
          return;
        }
        final terminalToolHits = batch.terminalToolHits;

        // 终止工具成功 → 回合原则上到此交付。但终止前必须先看一眼补充
        // 输入队列：补充消息只在每轮 LLM 调用前 drain，若玩家在回合期间
        // 发了消息（还在队列里），直接终止会让该消息随 finally 清队而
        // 丢失——玩家看到自己发了言，GM 却毫无反应。有排队内容时注入并
        // 继续下一轮（GM 对新输入做出反应、重新收尾），队列为空才终止。
        if (terminalToolHits.isNotEmpty) {
          final queued = drainSupplementaryInjections(
            '终止工具后',
            extraTags: const ['terminal_tool'],
          );
          if (queued.isEmpty) {
            LoggerService.instance.i(
                'Agent 循环因终止工具结束 (${terminalToolHits.join(', ')}, '
                'scenario=${_scenario.id})',
                category: LogCategory.ai,
                tags: ['agent', 'loop', 'terminal_tool', _scenario.id]);
            emit(const AgentDoneEvent());
            RetrySignals.instance.clear();
            return;
          }
          // 有排队内容：不 return，落入下方 round++ 继续下一轮，
          // GM 对新输入做出反应、重新收尾
        }

        // 本轮成功执行（含工具调用）→ 进入下一轮，重置重试计数
        roundRetryCount = 0;
        round++;
      } catch (e, stack) {
        // 不可重试的 HTTP 客户端错误（401/403 Key 无效、404 模型/端点不存在、
        // 402 余额不足、400/422 请求被拒）：重试不会自愈，短路重试预算直接
        // 抛给用户；按状态码分型让 UI 在错误条上给出对应修复动作。
        if (e is NonRetryableHttpException) {
          final kind = classifyAgentError(e);
          LoggerService.instance.w(
              'Agent 循环遇不可重试错误 (round=$round, status=${e.statusCode}, '
              'scenario=${_scenario.id})，跳过重试直接提示用户',
              category: LogCategory.ai,
              tags: ['agent', 'loop', 'non_retryable', _scenario.id]);
          emit(AgentErrorEvent(llmErrorUserMessage(e), errorKind: kind));
          RetrySignals.instance.clear();
          return;
        }
        // 瞬态网络错误（SocketException / TimeoutException / 5xx 等）
        // → round 级整体重试，保留 messages 上下文，避免多轮 ReAct 白跑
        if (isTransientNetworkError(e) &&
            roundRetryCount < _config.networkRetryPerRound) {
          roundRetryCount++;
          final shouldRetry = await _retry.backoffAndReport(
            round: round,
            attempt: roundRetryCount,
            error: e,
            stackTrace: stack,
            emittedChars: streamingResult.fullContent.length,
            emit: emit,
            cancellationToken: cancellationToken,
          );
          if (!shouldRetry) {
            return;
          }
          // 重发前修复消息尾部：本轮若有工具执行抛异常，messages 会残留
          // assistant(tool_calls) 与其部分 tool 结果的不配对状态，直接重发
          // 会被网关以 400 拒绝（且 400 归类为可重试，重试预算全部浪费）。
          repairUnpairedToolResults(messages, scenarioId: _scenario.id);
          continue; // 重试本轮，不递增 round
        }

        LoggerService.instance.e(
            'Agent 循环异常 (round $round, scenario=${_scenario.id}): $e',
            stackTrace: stack.toString(),
            category: LogCategory.ai,
            tags: ['agent', 'loop', 'error', _scenario.id]);
        // 终态文案:异常串直接渲染进聊天流,裸 toString() 对用户不可读
        emit(AgentErrorEvent(
          llmErrorUserMessage(e),
          errorKind: e is NonRetryableHttpException
              ? classifyAgentError(e)
              : AgentErrorKind.other,
        ));
        RetrySignals.instance.clear();
        return;
      }
    }

    if (cancellationToken?.isCancelled == true) {
      emit(const AgentDoneEvent());
      return;
    }
    LoggerService.instance.i(
        'Agent 达到最大轮数限制 (${_config.maxRounds}, scenario=${_scenario.id})，发起强制总结',
        category: LogCategory.ai,
        tags: ['agent', 'max_rounds', _scenario.id]);
    messages.add(ChatMessage(
      role: 'user',
      content: '请用一句话总结你已完成的操作。',
    ));
    try {
      // 总结与普通轮共用流消费者（超时/取消/usage/事件语义一致），但不提供
      // 工具定义，也绝不执行总结响应中的 tool_calls。
      await _streamConsumer.consume(
        streamingResult: StreamingResult(),
        messages: messages,
        round: round,
        emit: emit,
        cancellationToken: cancellationToken,
        includeTools: false,
      );
    } catch (e) {
      // 总结失败也不影响
      LoggerService.instance.w(
        'Agent max_rounds 总结失败: $e',
        category: LogCategory.ai,
        tags: ['agent', 'max_rounds', 'summary_failed'],
      );
    }
    emit(const AgentDoneEvent());
    RetrySignals.instance.clear();
    LoggerService.instance.i('Agent 循环完成（达到最大轮数, scenario=${_scenario.id}）',
        category: LogCategory.ai, tags: ['agent', 'loop_end', _scenario.id]);
  }
}
