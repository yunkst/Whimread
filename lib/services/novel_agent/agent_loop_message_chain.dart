/// AgentLoop 消息链改写工具
///
/// 存放会就地改写运行期 `messages` 的消息链操作（【后悔重置】截断、
/// 回合重试前配对修复），与 agent_loop.dart 库头声明的「消息链四方同步」
/// 不变量配套。任何改写 ① 的分支必须以事件通知 ②，不得直接触碰 session 状态。
library;

import 'dart:convert';

import 'package:novel_app/services/logger_service.dart';

import '../dsl_engine/llm_provider.dart';

/// 【后悔重置】工具名（AgentLoop 层拦截，不走场景 executor）
const String kDiscardOutputToolName = 'discard_output';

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

/// 修复「assistant(tool_calls) 缺配套 tool 结果」的消息尾部。
///
/// 回合级重试时若本轮有工具执行抛异常（含 dispatch_subagent 的
/// Future.wait 中途失败），messages 尾部会残留
/// `assistant(tool_calls=[A,B]) + tool(A)` 的不配对状态——OpenAI 兼容
/// 网关要求每个 toolCallId 都有配套 tool 结果，直接重发必 400。
/// 这里为缺失结果的每个 toolCallId 补一条显式 error 的 tool 消息：
/// 已成功工具的结果保留（副作用已落库，LLM 需要看到其结果），
/// 失败的显式告知（而非静默丢上下文）。重试后再次调用为幂等 no-op。
void repairUnpairedToolResults(
  List<ChatMessage> messages, {
  required String scenarioId,
}) {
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
      '(scenario=$scenarioId)',
      category: LogCategory.ai,
      tags: ['agent', 'loop', 'tool_pairing_repair', scenarioId],
    );
  }
}
