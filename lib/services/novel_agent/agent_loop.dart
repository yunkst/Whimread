/// Agent ReAct 循环核心
///
/// Phase 2: 实现思考-行动循环，管理 LLM 对话和工具调用
/// 重构: 依赖 AgentScenario 抽象，支持多场景切换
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
///   【后悔重置】、_repairUnpairedToolResults。新增分支时先读上面的规则。
/// ──────────────────────────────────────────────────────────────
library;

import 'dart:async';
import 'dart:convert';

import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/utils/cancellation_token.dart';
import 'package:novel_app/utils/retry_helper.dart'
    show
        NonRetryableHttpException,
        QuotaExhaustedException,
        RetryPolicy,
        RetryableHttpException,
        isTransientNetworkError;

import '../dsl_engine/llm_provider.dart';
import '../dsl_engine/retry_signals.dart';
import 'agent_event.dart';
import 'agent_scenario.dart';
import 'context_compactor.dart';
import 'tool_confirmation.dart';
import 'tool_result_formatter.dart';

/// 不可重试 HTTP 错误 → UI 分型（决定错误条动作）
AgentErrorKind _classifyAgentError(NonRetryableHttpException e) {
  if (e is QuotaExhaustedException) return AgentErrorKind.quotaExhausted;
  switch (e.statusCode) {
    case 401:
    case 403:
      return AgentErrorKind.authFailed;
    case 404:
      return AgentErrorKind.modelNotFound;
    default:
      return AgentErrorKind.other;
  }
}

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

/// 返回纯文本的工具名集合（结果不参与 JSON 解析与包装）
///
/// 这些工具的执行结果本身就是正文（如章节原文），不能也不应该被 [jsonDecode]
/// 当 JSON 解析后用 `{"raw": ...}` 包一层再给 LLM——那会让 LLM 看到 JSON 转义
/// 形态的正文（真换行变 `\n`、真引号变 `\"`），在"逐字复制"约束下陷入转义
/// 层数混乱，最终把字面 `\n` / `\"` 写入正文（反馈 id=4「json 混入原文」的
/// 根因）。此类工具的 rawResult 直接作为 tool message.content 送达 LLM。
const Set<String> _kPlainTextToolNames = {'read_chapter_content'};

/// 【后悔重置】工具名（AgentLoop 层拦截，不走场景 executor）
const String kDiscardOutputToolName = 'discard_output';

/// 一轮工具批次的执行结果（见 [_AgentLoopState 的 _executeRoundTools]）
class ToolBatchResult {
  /// 批次中途被取消（调用方应 emit AgentDoneEvent 并终止回合）
  final bool cancelled;

  /// 本轮成功执行的终止工具名（时间序）
  final List<String> terminalToolHits;

  const ToolBatchResult({
    this.cancelled = false,
    this.terminalToolHits = const [],
  });
}

/// 【后悔重置】核心：从消息链中撤回本回合尚未展示的展示类工具调用。
///
/// 语义（与玩家确认过）：
/// - 只撤**本回合**（最后一条 user 消息之后）且命中 [retractableToolNames]
///   的调用——回合内容等 AgentDone 才一次性展示，被撤的草稿玩家从未见过；
/// - [count] 非空且 >0 时只撤最近 [count] 条，null/<=0 = 本回合全部撤回；
/// - 既成事实类工具（update_game_state / roll_random_event /
///   create_scene_image）不在可撤集合——它们已落库/回填，撤回叙述会造成
///   状态与剧情不一致。
///
/// [messages] 原位变更（保持同一 List 对象——loop 内闭包捕获了它）：
/// 从 assistant 消息的 toolCalls 中剔除被撤调用（连带删其 tool 结果消息），
/// 剔空且无正文的 assistant 消息整条移除。LLM 下一轮即"忘掉"作废草稿。
///
/// 返回被撤回的 toolCallId（时间序）。
List<String> truncateRetractableToolCalls(
  List<ChatMessage> messages,
  Set<String> retractableToolNames, {
  int? count,
}) {
  if (retractableToolNames.isEmpty) return const [];
  // 本回合起点：最后一条 user 消息之后
  var turnStart = -1;
  for (var i = messages.length - 1; i >= 0; i--) {
    if (messages[i].role == 'user') {
      turnStart = i;
      break;
    }
  }
  if (turnStart < 0) return const [];

  // 自最新向旧收集待撤调用（按 [count] 截停）
  final removed = <String>[];
  outer:
  for (var i = messages.length - 1; i > turnStart; i--) {
    final calls = messages[i].toolCalls;
    if (calls == null) continue;
    for (final c in calls.reversed) {
      if (!retractableToolNames.contains(c.name)) continue;
      removed.add(c.id);
      if (count != null && count > 0 && removed.length >= count) {
        break outer;
      }
    }
  }
  if (removed.isEmpty) return const [];
  final removedIds = removed.toSet();

  // 原位重建回合区段：assistant 过滤 toolCalls，tool 结果按 id 剔除
  final regionStart = turnStart + 1;
  final rebuilt = <ChatMessage>[];
  for (var i = regionStart; i < messages.length; i++) {
    final m = messages[i];
    if (m.role == 'assistant' && m.toolCalls != null) {
      final keptCalls =
          m.toolCalls!.where((c) => !removedIds.contains(c.id)).toList();
      final hasContent = m.content != null && m.content!.isNotEmpty;
      if (keptCalls.isEmpty && !hasContent) continue; // 整条移除
      rebuilt.add(ChatMessage(
        role: 'assistant',
        content: m.content,
        toolCalls: keptCalls,
      ));
      continue;
    }
    if (m.role == 'tool' &&
        m.toolCallId != null &&
        removedIds.contains(m.toolCallId)) {
      continue; // 被撤调用的结果一并移除（保持 assistant↔tool 配对合法）
    }
    rebuilt.add(m);
  }
  messages.removeRange(regionStart, messages.length);
  messages.addAll(rebuilt);

  return removed.reversed.toList(); // 收集是自新向旧，翻回时间序
}

/// Agent 循环配置
class AgentLoopConfig {
  final int maxRounds;

  /// 给 LLM 的工具结果最大字符数（截断阈值）
  ///
  /// 默认 50000 字符 ≈ 12.5K tokens，覆盖单章正文（通常 3000-8000 字）。
  /// 实际截断逻辑委托给 [ToolResultFormatter]。LLM 始终拿到合法 JSON。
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

/// Agent ReAct 循环
///
/// 管理 LLM 对话、工具调用、确认流程。
/// 通过 [AgentScenario] 抽象支持不同场景的工具集和 system prompt。
class AgentLoop {
  final LlmProvider _llm;
  final AgentScenario _scenario;
  final AgentLoopConfig _config;
  final ContextCompactor _compactor;
  late final ToolResultFormatter _toolResultFormatter;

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
        _config = config ?? const AgentLoopConfig(),
        _compactor = ContextCompactor(
            config: (config ?? const AgentLoopConfig()).compaction) {
    _toolResultFormatter =
        ToolResultFormatter(maxChars: _config.toolResultMaxChars);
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
      // 由 _consumeLlmStream 一次性赋值（非 final：record 解构赋值需要）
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
        _maybeCompact(messages, systemPrompt, emit);

        // 1. 调用 LLM（流式 + 工具定义），逐 chunk 实时 emit 并累积。
        // streamingResult 由调用方持有传入：流中途失败（瞬态网络错误）时
        // catch 仍需读取 fullContent.length 构造 RetryEvent.emittedChars，
        // 让 session/projector 精确截断本轮已流出的 partial。
        (contentChunkCount, streamFinishReason) = await _consumeLlmStream(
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
            _forceCompaction = true;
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

        // 5. 执行工具调用（三种策略见 [_executeRoundTools]）
        final batch = await _executeRoundTools(
            toolCalls, messages, emit, cancellationToken);
        if (batch.cancelled) {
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
          final kind = _classifyAgentError(e);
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
          // 统一退避策略（与传输层 withRetry 同一 RetryPolicy）：
          // 含 jitter（防雷鸣群）+ Retry-After 感知（服务端权威指示优先）。
          final retryAfterMs =
              e is RetryableHttpException ? e.retryAfterMs : null;
          final delayMs = _config.retryPolicy.computeDelayMs(
            attempt: roundRetryCount,
            retryAfterMs: retryAfterMs,
            // 4xx（间歇网关 400 实测恢复窗口 10–25s）用秒级退避基准,
            // 与传输层 withRetry 同一策略,避免两层节奏漂移。
            statusCode: e is RetryableHttpException ? e.statusCode : null,
          );
          final delay = Duration(milliseconds: delayMs);
          LoggerService.instance.w(
            'Agent 轮级网络重试 (round=$round, $roundRetryCount/${_config.networkRetryPerRound}, '
            '${delay.inMilliseconds}ms, ${e.runtimeType}: $e)',
            category: LogCategory.ai,
            stackTrace: stack.toString(),
            tags: ['agent', 'loop', 'round_retry', _scenario.id],
          );
          // 走事件流 emit RetryEvent：session/projector 据 emittedChars 丢弃
          // 本轮已流出的 partial 文本（不丢的话，重试后的完整输出会与残缺
          // 前缀拼接进 streamingSegments 并落库）。
          emit(RetryEvent(
            attempt: roundRetryCount,
            maxAttempts: _config.networkRetryPerRound,
            delayMs: delayMs,
            errorText: e.toString(),
            emittedChars: streamingResult.fullContent.length,
          ));
          // 直接调 RetrySignals 走 UI 横幅(绕开 shouldMainSessionHandleEvent
          // 过滤,子 Agent 重试也能显示 — spec §3.1.1 方案 B)。
          try {
            RetrySignals.instance.reportRound(
              attempt: roundRetryCount,
              maxAttempts: _config.networkRetryPerRound,
              delayMs: delayMs,
              error: e,
            );
          } catch (_) {
            // report 失败不影响重试主流程
          }
          await Future<void>.delayed(delay);
          // 退避期间收到取消 → 优雅结束，不再重试
          if (cancellationToken?.isCancelled == true) {
            LoggerService.instance.i(
                'Agent 重试退避期间被取消 (round=$round, scenario=${_scenario.id})',
                category: LogCategory.ai,
                tags: [
                  'agent',
                  'loop',
                  'round_retry',
                  'cancelled',
                  _scenario.id
                ]);
            emit(const AgentDoneEvent());
            RetrySignals.instance.clear();
            return;
          }
          // 重发前修复消息尾部：本轮若有工具执行抛异常，messages 会残留
          // assistant(tool_calls) 与其部分 tool 结果的不配对状态，直接重发
          // 会被网关以 400 拒绝（且 400 归类为可重试，重试预算全部浪费）。
          _repairUnpairedToolResults(messages);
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
              ? _classifyAgentError(e)
              : AgentErrorKind.other,
        ));
        RetrySignals.instance.clear();
        return;
      }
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
      // 流式总结：逐 chunk emit
      await for (final chunk in _llm.chatStreamWithTools(messages: messages)) {
        if (chunk.isContent) {
          emit(TextDeltaEvent(chunk.contentChunk!));
        }
      }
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

  /// 上下文压缩检查（每轮 LLM 调用前，就地改写 [messages]）。
  ///
  /// 防止 messages 无限增长导致超出 LLM 上下文窗口。触发条件：字符阈值 /
  /// 启发式 token 阈值（无 usage 时的 fallback）/ 真实 promptTokens 超限
  /// （上一轮 LLM usage，最准）/ finish_reason=length 强制。无可压缩内容
  /// （如首轮即 length：无老消息可丢）时不 apply 不 emit，避免插入
  /// "丢弃 0 条"的空压缩提示污染上下文与 DB marker。
  void _maybeCompact(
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
            : '超过阈值 (${_config.compaction.maxContextChars} 字符 / '
                '${_config.compaction.maxContextTokens} tokens)');
    LoggerService.instance.w(
      '触发上下文压缩: 消息总量 ${messages.length} 条，$triggerDesc',
      category: LogCategory.ai,
      tags: ['agent', 'compaction', 'triggered', _scenario.id],
    );
    final result = _compactor.compact(
      messages: messages,
      systemPrompt: systemPrompt,
    );
    if (result.droppedMessageCount == 0 && result.rewrittenContent.isEmpty) {
      LoggerService.instance.w(
        '压缩无内容可丢弃，跳过 (messages=${messages.length}, '
        'chars=${result.originalChars}, scenario=${_scenario.id})',
        category: LogCategory.ai,
        tags: ['agent', 'compaction', 'skipped', _scenario.id],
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

  /// 调用 LLM 并消费本轮流式响应：订阅 + 逐 chunk emit + 分类累积。
  ///
  /// chunk 直接累积进调用方持有的 [streamingResult]（就地写入）——流中途
  /// 失败时 catch 仍能读到已流出的 partial。返回
  /// `(contentChunkCount, streamFinishReason)`。
  ///
  /// - 流式超时：超过 [AgentLoopConfig.llmStreamTimeout] 无事件到达 →
  ///   TimeoutException（由 [run] 的 catch 判定为瞬态网络错误触发轮级重试）
  /// - cancelBehavior=immediate 时注册取消监听：cancel 即刻 cancel
  ///   subscription 秒级退出（子 Agent）；graceful（默认/主 Agent）保持
  ///   "本轮输出完再停"语义。处理逻辑与原 await for 完全等价。
  /// - reasoning delta 仅 emit UI（文字游戏"GM 思考"开关），不入
  ///   streamingResult、不影响历史与压缩；usage 被动消费记录
  ///   [_lastPromptTokens]（下一轮压缩判定的真实 token 依据）。
  Future<(int, String?)> _consumeLlmStream({
    required StreamingResult streamingResult,
    required List<ChatMessage> messages,
    required int round,
    required void Function(AgentEvent) emit,
    required CancellationToken? cancellationToken,
  }) async {
    final toolsCount = _scenario.tools.length;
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
      tools: _scenario.tools,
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
          _lastPromptTokens = usage.promptTokens;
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

  /// 修复「assistant(tool_calls) 缺配套 tool 结果」的消息尾部。
  ///
  /// 回合级重试时若本轮有工具执行抛异常（含 dispatch_subagent 的
  /// Future.wait 中途失败），messages 尾部会残留
  /// `assistant(tool_calls=[A,B]) + tool(A)` 的不配对状态——OpenAI 兼容
  /// 网关要求每个 toolCallId 都有配套 tool 结果，直接重发必 400。
  /// 这里为缺失结果的每个 toolCallId 补一条显式 error 的 tool 消息：
  /// 已成功工具的结果保留（副作用已落库，LLM 需要看到其结果），
  /// 失败的显式告知（而非静默丢上下文）。重试后再次调用为幂等 no-op。
  void _repairUnpairedToolResults(List<ChatMessage> messages) {
    // 定位最后一条 assistant 消息：无 toolCalls（纯文本轮或尚未注入
    // 本轮 tool_calls）说明没有待配对的工具声明，无需修复。
    var assistantIdx = -1;
    for (var i = messages.length - 1; i >= 0; i--) {
      if (messages[i].role == 'assistant') {
        assistantIdx = i;
        break;
      }
    }
    if (assistantIdx < 0) return;
    final toolCalls = messages[assistantIdx].toolCalls;
    if (toolCalls == null || toolCalls.isEmpty) return;

    // 收集该 assistant 之后已应答的 toolCallId
    final answered = <String>{};
    for (var i = assistantIdx + 1; i < messages.length; i++) {
      final id = messages[i].toolCallId;
      if (messages[i].role == 'tool' && id != null) answered.add(id);
    }

    var repaired = 0;
    for (final call in toolCalls) {
      if (answered.contains(call.id)) continue;
      messages.add(ChatMessage(
        role: 'tool',
        toolCallId: call.id,
        content: jsonEncode(<String, dynamic>{
          'error': 'tool_execution_aborted',
          'message': '工具 ${call.name} 执行被异常中断，结果未产生或未送达。'
              '如需该信息请在重试后重新调用。',
        }),
      ));
      repaired++;
    }
    if (repaired > 0) {
      LoggerService.instance.w(
        '回合重试前修复 tool 配对: 补齐 $repaired 条缺失的 tool 结果 '
        '(scenario=${_scenario.id})',
        category: LogCategory.ai,
        tags: ['agent', 'loop', 'tool_pairing_repair', _scenario.id],
      );
    }
  }

  /// 执行一轮的工具调用批次——round 主循环与工具策略之间的唯一接口。
  ///
  /// 三种策略，按 toolCalls 声明序分派：
  /// - **普通工具**：串行执行（[AgentScenario.executeTool]），tool 结果按序入链；
  /// - **dispatch_subagent**：先收集，普通工具全部跑完后再 Future.wait 并行
  ///   （子 Agent 间互不阻塞，也避免与普通工具并发产生不可预测的时序）；
  /// - **【后悔重置】**（[kDiscardOutputToolName]）：loop 层拦截
  ///   （[_handleDiscardOutput]，不走场景 executor）。
  ///
  /// 返回 [ToolBatchResult]：
  /// - [ToolBatchResult.cancelled]：批次中途被取消——调用方应立即 emit
  ///   AgentDoneEvent 并终止回合（保留原检查点 C 语义，不在本方法内 emit）；
  /// - [ToolBatchResult.terminalToolHits]：本轮成功执行的终止工具名
  ///   （[AgentScenario.terminalToolNames]），供调用方判定回合终点。
  ///
  /// 消息链不变量（任何新增工具策略必须遵守，见库头「消息链四方同步」）：
  /// 本方法内所有写入都只作用于本地 [messages]（下一轮 LLM 上下文）；
  /// 影响展示/持久化的变更（如撤回）必须以事件形式通知 session，
  /// 不得在本方法内直接触碰 session 状态。
  Future<ToolBatchResult> _executeRoundTools(
    List<ToolCall> toolCalls,
    List<ChatMessage> messages,
    void Function(AgentEvent) emit,
    CancellationToken? cancellationToken,
  ) async {
    final subagentCalls = <ToolCall>[];
    final terminalToolHits = <String>[];
    for (final call in toolCalls) {
      // 检查点 C：批量工具执行中途被取消，跳过剩余工具
      if (cancellationToken?.isCancelled == true) {
        LoggerService.instance.i(
            'Agent 循环已取消，跳过工具 ${call.name} 及后续工具 (scenario=${_scenario.id})',
            category: LogCategory.ai,
            tags: ['agent', 'loop', 'cancelled', _scenario.id]);
        return const ToolBatchResult(cancelled: true);
      }

      if (call.name == 'dispatch_subagent') {
        subagentCalls.add(call);
        continue;
      }

      if (call.name == kDiscardOutputToolName) {
        final (toolMessage, removedIds) =
            _handleDiscardOutput(call, messages, emit);
        messages.add(toolMessage);
        if (removedIds.isNotEmpty) {
          emit(DraftDiscardedEvent(removedIds));
        }
        continue;
      }

      final (toolMessage, toolOk) =
          await _executeSingleTool(call, emit, cancellationToken);
      messages.add(toolMessage);
      if (toolOk && _scenario.terminalToolNames.contains(call.name)) {
        terminalToolHits.add(call.name);
      }
    }

    // 子 Agent 并行派发：同一轮内多个 dispatch_subagent 互不阻塞。
    // 并行结束后按原序 append 到 messages（保持顺序可预测）。
    if (subagentCalls.isNotEmpty) {
      // 检查点 C（再次）：派发子 Agent 前再确认未被取消
      if (cancellationToken?.isCancelled == true) {
        LoggerService.instance.i(
            'Agent 循环已取消，跳过 ${subagentCalls.length} 个 dispatch_subagent (scenario=${_scenario.id})',
            category: LogCategory.ai,
            tags: ['agent', 'loop', 'cancelled', _scenario.id]);
        return const ToolBatchResult(cancelled: true);
      }
      final parallelResults = await Future.wait(subagentCalls.map(
        (call) async {
          final (toolMessage, toolOk) =
              await _executeSingleTool(call, emit, cancellationToken);
          return (call.name, toolMessage, toolOk);
        },
      ));
      for (final (name, toolMessage, toolOk) in parallelResults) {
        messages.add(toolMessage);
        // 并行派发也守终止工具（防御：当前无场景这样声明）
        if (toolOk && _scenario.terminalToolNames.contains(name)) {
          terminalToolHits.add(name);
        }
      }
    }

    return ToolBatchResult(terminalToolHits: terminalToolHits);
  }

  /// 【后悔重置】（[kDiscardOutputToolName]）的 loop 层处理。
  ///
  /// 不走 [_executeSingleTool]：撤回要动本函数外局部捕获的 messages 列表，
  /// 场景 executor 拿不到。做三件事：
  /// 1. 照常 emit ToolCallStart/End（通用聊天的工具卡、session 待定稿段
  ///    与普通工具同构，回合收尾时 discard 调用本身会正常入链留痕）；
  /// 2. 截断 messages（[truncateRetractableToolCalls]）——LLM 下一轮即
  ///    "忘掉"被撤的作废草稿；
  /// 3. 返回带精确撤回条数的 tool 结果消息（给 LLM 的反馈，含继续创作的指引）。
  ///
  /// 返回 (tool 消息, 被撤回的 toolCallId 时间序)。被撤 id 非空时由调用方
  /// emit [DraftDiscardedEvent]，session 据此同步清待定稿段。
  (ChatMessage, List<String>) _handleDiscardOutput(
    ToolCall call,
    List<ChatMessage> messages,
    void Function(AgentEvent) emit,
  ) {
    emit(ToolCallStartEvent(call.name, call.arguments, call.id));

    final rawCount = call.arguments['count'];
    final count = rawCount is num
        ? rawCount.toInt()
        : rawCount is String
            ? int.tryParse(rawCount)
            : null;
    final removed = truncateRetractableToolCalls(
      messages,
      _scenario.retractableToolNames,
      count: count,
    );

    final content = jsonEncode(<String, dynamic>{
      'ok': true,
      'discarded': removed.length,
      'message': removed.isEmpty
          ? '本回合没有可撤回的内容（可撤回的只有尚未展示的旁白/台词/选项）'
          : '已撤回本回合最近 ${removed.length} 条内容（玩家从未看到）。'
              '请基于当前设定重新创作，避免重复同样的问题；完成后照常调用 '
              'present_choices 收尾。',
    });
    emit(ToolCallEndEvent(
      call.name,
      call.id,
      content,
      fullResult: content,
      success: true,
    ));
    LoggerService.instance.w(
      '后悔重置: 撤回本回合 ${removed.length} 条展示类调用 '
      '(scenario=${_scenario.id}, ids=${removed.join(',')})',
      category: LogCategory.ai,
      tags: ['agent', 'loop', 'discard_output', _scenario.id],
    );
    return (
      ChatMessage(role: 'tool', content: content, toolCallId: call.id),
      removed,
    );
  }

  ///
  /// 执行单个工具并返回 (tool 消息, 是否成功)。
  ///
  /// 串行与并行路径共用本方法，tool 消息都由调用方 append 到 messages
  /// （串行原地 add、并行收集后顺序 add）。成功标记供终止工具判定用
  /// （[AgentScenario.terminalToolNames]）：纯文本工具恒成功，JSON 工具按
  /// 结果里有无 `error` 判——该标志同时经 ToolCallEndEvent 落库为工具状态，
  /// 是"调用是否失败"的唯一真理源（投影器等下游直接读状态，不重复解析）。
  Future<(ChatMessage, bool)> _executeSingleTool(
    ToolCall call,
    void Function(AgentEvent) emit,
    CancellationToken? cancellationToken,
  ) async {
    LoggerService.instance.i('工具调度: ${call.name} (scenario=${_scenario.id})',
        category: LogCategory.ai,
        tags: ['agent', 'tool', call.name, _scenario.id]);
    emit(ToolCallStartEvent(call.name, call.arguments, call.id));

    // 流式进度节流：仅 rewrite_chapter / update_chapter_content 这类
    // 内部走 LLM 流式的工具会触发 onProgress 回调。
    // - 首个非空 chunk 必发，避免短章节全程无进度
    // - 之后每累计 100 字发一次（一章 ~3000 字约 30 次，UI 刷新可控）
    // - 流结束不强制最后一次 emit：紧随其后的 ToolCallEndEvent 会切到 completed
    const progressThreshold = 100;
    var lastEmittedChars = 0;
    var firstProgressEmitted = false;

    // 执行工具（委托给场景），流式进度按 100 字节流上报。
    //
    // 兜底约定：场景内部异常统一转 error JSON 交给 LLM 自行纠正，
    // 而非冒泡到回合级 catch——后者一旦被判瞬态就整轮重试，并会中断
    // 已成功工具的结果交付（触发 _repairUnpairedToolResults 补偿）。
    // ToolExecutor 路径已有内部兜底，这里对直接实现 executeTool 的
    // 场景补齐同一约定，使「场景只需写业务」成为循环层强约束。
    String rawResult;
    // 破坏性工具强制人工确认（提示注入防线）：未获批准不执行，
    // 以 user_denied 错误结果返回给 LLM，避免静默删章/删角色。
    final bool approved =
        await ToolConfirmation.request(call.name, call.arguments);
    if (!approved) {
      LoggerService.instance.w(
        '高风险工具被用户拒绝: ${call.name} (scenario=${_scenario.id})',
        category: LogCategory.ai,
        tags: ['agent', 'tool', call.name, 'user_denied', _scenario.id],
      );
      rawResult = jsonEncode(<String, dynamic>{
        'error': 'user_denied',
        'message': '用户拒绝执行高风险操作：${ToolConfirmation.displayName(call.name)}',
      });
    } else {
      try {
        rawResult = await _scenario.executeTool(
          call.name,
          call.arguments,
          onProgress: (n) {
            if (!firstProgressEmitted) {
              firstProgressEmitted = true;
              lastEmittedChars = n;
              emit(ToolProgressEvent(call.id, n));
            } else if (n - lastEmittedChars >= progressThreshold) {
              lastEmittedChars = n;
              emit(ToolProgressEvent(call.id, n));
            }
          },
          toolCallId: call.id, // 任务 7 透传父 toolCallId，供 dispatch_subagent 用
        );
      } catch (e, stack) {
        // 取消语义不走兜底：保持向上传播由回合级取消检查处理
        if (cancellationToken?.isCancelled == true) rethrow;
        LoggerService.instance.e(
          '工具执行异常转 error JSON: ${call.name}, $e',
          stackTrace: stack.toString(),
          category: LogCategory.ai,
          tags: ['agent', 'tool', call.name, 'execution_failed', _scenario.id],
        );
        rawResult = jsonEncode(<String, dynamic>{
          'error': 'execution_failed',
          'message': '工具 ${call.name} 执行异常: $e',
        });
      }
    }

    // 工具结果格式化：截断逻辑委托给 ToolResultFormatter。
    // llm = 合法 JSON（可能截断），给 LLM；full = 完整版，给 DB。
    //
    // 纯文本特例工具（[_kPlainTextToolNames]）：rawResult 本身就是正文，
    // 跳过 jsonDecode + JSON 包装，按字符截断后原样送达 LLM。
    if (_kPlainTextToolNames.contains(call.name)) {
      final plain = _toolResultFormatter.formatPlainText(rawResult);
      final resultStr = plain.llm;
      final fullResultStr = plain.full;

      if (resultStr.length < fullResultStr.length) {
        LoggerService.instance.d(
          '工具结果截断: ${call.name} originalLen=${fullResultStr.length} → ${resultStr.length}',
          category: LogCategory.ai,
          tags: ['agent', 'tool', call.name, 'truncated'],
        );
      }

      emit(ToolCallEndEvent(
        call.name,
        call.id,
        resultStr,
        fullResult: fullResultStr,
        success: true,
      ));
      LoggerService.instance.i(
          '工具完成: ${call.name} (success=true, resultLen=${resultStr.length}, fullLen=${fullResultStr.length}, scenario=${_scenario.id})',
          category: LogCategory.ai,
          tags: [
            'agent',
            'tool',
            call.name,
            'plain_text',
            'success',
            _scenario.id
          ]);
      return (
        ChatMessage(
          role: 'tool',
          content: resultStr,
          toolCallId: call.id,
        ),
        true,
      );
    }

    Map<String, dynamic> result;
    try {
      result = jsonDecode(rawResult) as Map<String, dynamic>;
    } catch (_) {
      LoggerService.instance.w(
        '工具结果 JSON 解析失败: ${call.name}, raw=${rawResult.length}字符',
        category: LogCategory.ai,
        tags: ['agent', 'tool', call.name, 'json_parse_failed'],
      );
      result = {'raw': rawResult};
    }

    final formatted = _toolResultFormatter.format(result);
    final resultStr = formatted.llm;
    final fullResultStr = formatted.full;

    if (resultStr.length < fullResultStr.length) {
      LoggerService.instance.d(
        '工具结果截断: ${call.name} originalLen=${fullResultStr.length} → ${resultStr.length}',
        category: LogCategory.ai,
        tags: ['agent', 'tool', call.name, 'truncated'],
      );
    }

    final toolMessage = ChatMessage(
      role: 'tool',
      content: resultStr,
      toolCallId: call.id,
    );

    final toolSuccess = !result.containsKey('error');
    emit(ToolCallEndEvent(
      call.name,
      call.id,
      resultStr,
      fullResult: fullResultStr,
      success: toolSuccess,
    ));
    final errorSuffix = toolSuccess ? '' : ', error=${result['error']}';
    LoggerService.instance.i(
        '工具完成: ${call.name} (success=$toolSuccess$errorSuffix, resultLen=${resultStr.length}, fullLen=${fullResultStr.length}, scenario=${_scenario.id})',
        category: LogCategory.ai,
        tags: [
          'agent',
          'tool',
          call.name,
          toolSuccess ? 'success' : 'error',
          _scenario.id
        ]);

    return (toolMessage, toolSuccess);
  }
}
