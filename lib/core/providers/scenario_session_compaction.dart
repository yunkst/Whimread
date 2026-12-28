/// ScenarioSession 的上下文压缩处理单元（part of scenario_session.dart）
///
/// 职责：收到 CompactionEvent 后同步裁剪内存消息链、应用 P1 预剪枝改写
/// （压缩前坐标 → 压缩后坐标平移），并以内存为基准原子重写 DB。
part of 'scenario_session.dart';

mixin ScenarioSessionCompaction {
  // 应用方（ScenarioSession）提供的依赖——本单元的全部外部接触面：
  List<ChatMessage> get _agentMessages;
  AgentChatState get _state;
  set _state(AgentChatState value);
  List<AgentChatMessage> get _uiMessages;
  AgentSessionPersistence get _persistence;
  String get scenarioId;

  /// 处理上下文压缩事件 — 同步裁剪内存 + apply 预剪枝改写 + 删/重写 DB
  void _handleCompaction(CompactionEvent e) {
    final cut = e.droppedAgentFromIndex;
    if (cut < 0 || (cut == 0 && e.rewrittenContent.isEmpty)) return;
    final removed = cut.clamp(0, _agentMessages.length);

    // 1) 有裁剪才移除前缀并插入压缩提示；仅预剪枝时保持原消息序列。
    if (cut > 0) {
      _agentMessages.removeRange(0, removed);
      _agentMessages.insert(
          0, ChatMessage(role: 'system', content: e.compactionNote));
    }

    // 2) apply 预剪枝改写。index 已是压缩前 agent 坐标；cut>0 时先平移
    //    -cut，再 +1 抵消头部 marker，cut=0 时索引不变。
    int appliedRewrite = 0;
    for (final entry in e.rewrittenContent) {
      if (entry.index < cut) continue;
      final newIdx = cut > 0 ? entry.index - cut + 1 : entry.index;
      if (newIdx < 0 || newIdx >= _agentMessages.length) continue;
      final old = _agentMessages[newIdx];
      if (old.role != 'tool') continue;
      _agentMessages[newIdx] = ChatMessage(
        role: old.role,
        content: entry.newContent,
        name: old.name,
        toolCallId: old.toolCallId,
        toolCalls: old.toolCalls,
      );
      appliedRewrite++;
    }

    _state = _state.copyWith(messages: _uiMessages);
    LoggerService.instance.i(
      'ScenarioSession [$scenarioId] 压缩: 移除前 $removed 条 agent 消息, '
      '改写 $appliedRewrite 条 tool result, 剩余 ${_agentMessages.length} 条',
      category: LogCategory.ai,
      tags: ['session', 'compaction', 'trim', scenarioId],
    );
    if (cut > 0 || appliedRewrite > 0) {
      unawaited(
          _persistence.rewriteAgentMessagesInDb(cut, logTag: 'compaction_db'));
    }
  }
}
