/// ScenarioSession 的 UI 投影单元（part of scenario_session.dart）
///
/// 纯函数：把 agent 视角的 `List<ChatMessage>` 投影成 UI 的
/// `List<AgentChatMessage>`（含 segments），并解析 user 内容中的图片占位文本。
/// 不读状态、不调 DB、不依赖 Riverpod——内存路径与 hydrate 路径共用同一组函数，
/// 测试通过 [ScenarioSession.projectUiMessagesForTest] 直接访问。
part of 'scenario_session.dart';

/// 占位文本契约：用户上传图片时拼进 content，供 agent 识别 + 投影层还原。
/// 格式：[用户上传了图片 mediaId=<mediaId>]
final RegExp _imagePlaceholderRe = RegExp(r'\[用户上传了图片 mediaId=([^\]]+)\]');

/// 把 user 消息的 content（可能含图片占位文本）解析成 segments。
/// 占位文本 [用户上传了图片 mediaId=xxx] → ImageSegment；其余文本 → TextSegment。
List<AgentChatSegment> _parseUserSegments(String content) {
  final segments = <AgentChatSegment>[];
  int lastEnd = 0;
  for (final match in _imagePlaceholderRe.allMatches(content)) {
    // 占位之前的文本（非空才加）
    if (match.start > lastEnd) {
      final text = content.substring(lastEnd, match.start).trim();
      if (text.isNotEmpty) segments.add(TextSegment(text));
    }
    segments.add(ImageSegment(mediaId: match.group(1)!));
    lastEnd = match.end;
  }
  // 尾部剩余文本
  if (lastEnd < content.length) {
    final text = content.substring(lastEnd).trim();
    if (text.isNotEmpty) segments.add(TextSegment(text));
  }
  if (segments.isEmpty) return [TextSegment(content)];
  return segments;
}

/// 投影：agent ChatMessage 列表 → UI AgentChatMessage 列表
///
/// 规则：
/// - system：压缩提示（[上下文压缩|...]）→ AgentChatRole.marker；
///   其余 system（sys_prompt 等）跳过。
/// - user：直接转 AgentChatMessage.user，同时充当回合边界。
/// - assistant：同一回合（相邻两条 user 之间）的连续 assistant 消息合并为
///   一条 AgentChatMessage，segments 按时序拼接（text → tool → text → …），
///   与流式态 _pendingSegments 的结构一致，避免回合结束时一个气泡被
///   LLM 协议的轮次边界拆成多个气泡。
/// - tool：已被前一个 assistant 吸收，跳过。
List<AgentChatMessage> _projectUiMessages(List<ChatMessage> agentMsgs) {
  final ui = <AgentChatMessage>[];

  /// 当前回合的 segments 累积（两条 user / marker 之间）；null = 无进行中回合
  List<AgentChatSegment>? turnSegments;

  void flushTurn() {
    final segs = turnSegments;
    turnSegments = null;
    if (segs == null || segs.isEmpty) return;
    ui.add(AgentChatMessage.assistantFromSegments(segs));
  }

  for (var i = 0; i < agentMsgs.length; i++) {
    final m = agentMsgs[i];
    switch (m.role) {
      case 'system':
        // 压缩提示 system → marker（同时切断当前回合合并组）；
        // 其余 system（sys_prompt 等）仍 continue
        final note = CompactionNoteParser.parse(m.content ?? '');
        if (note != null) {
          flushTurn();
          ui.add(AgentChatMessage.compactionMarker(note));
        }
        continue;
      case 'user':
        flushTurn();
        ui.add(AgentChatMessage.userFromSegments(
            _parseUserSegments(m.content ?? '')));
        break;
      case 'assistant':
        final segs = turnSegments ??= <AgentChatSegment>[];
        if (m.content != null && m.content!.isNotEmpty) {
          segs.add(TextSegment(m.content!));
        }
        for (final tc in m.toolCalls ?? const <ToolCall>[]) {
          final toolMsg = _findToolResult(agentMsgs, i, tc.id);
          segs.add(ToolCallSegment(AgentToolCall(
            id: tc.id,
            name: tc.name,
            arguments: tc.arguments,
            status: toolMsg == null
                ? AgentToolStatus.running
                : _toolResultSucceeded(toolMsg.content)
                    ? AgentToolStatus.completed
                    : AgentToolStatus.error,
            result: toolMsg?.content,
          )));
        }
        break;
      case 'tool':
        // 已被 assistant 吸收
        break;
      default:
        break;
    }
  }
  flushTurn();
  return ui;
}

/// 工具结果只要包含 error 字段就是失败；纯文本工具没有该字段。
/// 投影历史时不能把“有结果”误当成“执行成功”。
bool _toolResultSucceeded(String? content) {
  if (content == null || content.isEmpty) return true;
  try {
    final decoded = jsonDecode(content);
    return decoded is! Map<String, dynamic> || !decoded.containsKey('error');
  } catch (_) {
    return true;
  }
}

/// 从 fromIndex+1 开始找 role='tool' 且 toolCallId 匹配的消息
ChatMessage? _findToolResult(
    List<ChatMessage> msgs, int fromIndex, String toolCallId) {
  for (var i = fromIndex + 1; i < msgs.length; i++) {
    final m = msgs[i];
    if (m.role == 'tool' && m.toolCallId == toolCallId) return m;
    if (m.role == 'assistant' || m.role == 'user') break;
  }
  return null;
}

/// UI 消息索引 → agent 消息索引（rollback 用）。
///
/// `_uiMessages` 包含 user 和 assistant 回合（system/tool 被跳过/吸收，
/// 且同一回合的连续 assistant 消息合并为一条 UI 消息），因此按投影分组计数：
/// assistant 只有在不处于「上一条可见消息也是 assistant」的合并运行中时
/// 才算新的 UI 条目。找不到返回 -1。
int _findAgentIndexForUiIndex(List<ChatMessage> agentMsgs, int index) {
  int agentIdx = -1;
  int uiCount = 0;
  bool inAssistantRun = false;
  for (int i = 0; i < agentMsgs.length; i++) {
    final role = agentMsgs[i].role;
    if (role == 'system' || role == 'tool') continue;
    if (role == 'assistant' && inAssistantRun) continue;
    if (uiCount == index) {
      agentIdx = i;
      break;
    }
    uiCount++;
    inAssistantRun = role == 'assistant';
  }
  return agentIdx;
}
