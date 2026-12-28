/// AgentLoop 工具批次执行器
///
/// 负责一轮 tool_calls 的分派与执行：普通工具串行、dispatch_subagent 并行、
/// 【后悔重置】discard_output 拦截；以及单工具执行、人工确认、进度节流、
/// 结果格式化与 ToolCallStart/End 事件发射。行为从 agent_loop.dart 原样拆出。
library;

import 'dart:convert';

import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/utils/cancellation_token.dart';

import '../dsl_engine/llm_provider.dart';
import 'agent_event.dart';
import 'agent_loop_config.dart';
import 'agent_loop_message_chain.dart';
import 'agent_scenario.dart';
import 'tool_confirmation.dart';
import 'tool_result_formatter.dart';

/// 返回纯文本的工具名集合（结果不参与 JSON 解析与包装）
///
/// 这些工具的执行结果本身就是正文（如章节原文），不能也不应该被 [jsonDecode]
/// 当 JSON 解析后用 `{"raw": ...}` 包一层再给 LLM——那会让 LLM 看到 JSON 转义
/// 形态的正文（真换行变 `\n`、真引号变 `\"`），在"逐字复制"约束下陷入转义
/// 层数混乱，最终把字面 `\n` / `\"` 写入正文（反馈 id=4「json 混入原文」的
/// 根因）。此类工具的 rawResult 直接作为 tool message.content 送达 LLM。
const Set<String> _kPlainTextToolNames = {'read_chapter_content'};

/// 一轮工具批次的执行结果（见 [AgentLoopToolRunner.executeRoundTools]）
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

/// 执行一轮工具调用批次的协作者。
class AgentLoopToolRunner {
  final AgentScenario _scenario;
  final ToolResultFormatter _toolResultFormatter;

  AgentLoopToolRunner({
    required AgentScenario scenario,
    required AgentLoopConfig config,
  })  : _scenario = scenario,
        _toolResultFormatter =
            ToolResultFormatter(maxChars: config.toolResultMaxChars);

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
  Future<ToolBatchResult> executeRoundTools(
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
    // 已成功工具的结果交付（触发 repairUnpairedToolResults 补偿）。
    // ToolExecutor 路径已有内部兜底，这里对直接实现 executeTool 的
    // 场景补齐同一约定，使「场景只需写业务」成为循环层强约束。
    String rawResult;
    // 破坏性工具强制人工确认（提示注入防线）：未获批准不执行，
    // 以 user_denied 错误结果返回给 LLM，避免静默删章/删角色。
    if (cancellationToken?.isCancelled == true) {
      return (
        ChatMessage(
          role: 'tool',
          content: jsonEncode({'error': 'cancelled', 'message': '执行前已取消'}),
          toolCallId: call.id,
        ),
        false,
      );
    }
    final bool approved = await ToolConfirmation.request(
        call.name, call.arguments,
        cancellationToken: cancellationToken);
    if (cancellationToken?.isCancelled == true || !approved) {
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
        if (cancellationToken?.isCancelled == true) {
          return (
            ChatMessage(
              role: 'tool',
              content:
                  jsonEncode({'error': 'cancelled', 'message': '工具执行后已取消'}),
              toolCallId: call.id,
            ),
            false,
          );
        }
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
