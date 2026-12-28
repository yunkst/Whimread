/// ScenarioSession 的重试单元（part of scenario_session.dart）
///
/// 职责：回合级重试（[retryLastRound]，砍失败轮 + resume 续跑）与
/// 工具级重试（[retryToolCall]，四阶段：防御取消 → 倒查目标 → 重建执行
/// → 三处同步更新）。从主类拆出的组织性单元——主类收敛为「会话编排 +
/// 标注重写 + 上下文构造」，与 [ScenarioSessionMessageChain]（消息链与
/// 事件路由）并列。
///
/// **拆分规矩**（防私有成员抽象面膨胀）：
/// - 本单元通过下方「外部接触面」访问应用方成员；声明面成员数不得增长，
///   新增依赖优先走既有成员或协作类参数。
/// - 调用消息链单元（ScenarioSessionMessageChain）的成员
///   （_handleSelectNovelFromResult / _handleSideStoryFromResult）同样
///   需在本面声明——mixin 只能调自己声明面内的成员，同为 part 不例外。
part of 'scenario_session.dart';

mixin ScenarioSessionRetry {
  // ── 应用方（ScenarioSession）提供的依赖——本单元的全部外部接触面 ──
  List<AgentChatSegment> get _pendingSegments;
  List<ChatMessage> get _agentMessages;
  AgentChatState get _state;
  set _state(AgentChatState value);
  List<AgentChatMessage> get _uiMessages;
  String get scenarioId;
  int? get _sessionId;
  int? get _failedRoundStartIndex;
  set _failedRoundStartIndex(int? value);
  AgentSessionPersistence get _persistence;
  Ref get _ref;
  Future<void> cancel();
  void _notifyStateChanged();
  void _notifyStateError(String message);
  Future<void> _resumeAgentRun();
  Future<AgentScenarioContext> _buildScenarioContext(
      {CancellationToken? cancellationToken});
  set _runCancellationToken(CancellationToken? value);
  // 消息链单元（ScenarioSessionMessageChain）的具体成员——重试 select_novel /
  // create_novel / create_side_story 成功后同步会话状态，与正常
  // ToolCallEndEvent 路径一致。
  void _handleSelectNovelFromResult(String? result);
  void _handleSideStoryFromResult(String? result);

  /// 重试上次失败的 Agent 回合（仅重试当前这一轮 LLM 请求，保留之前成功的多轮 ReAct）。
  ///
  /// 失败轮的 partial 已通过 [_failedRoundStartIndex] 标记：
  /// - 砍除 [_failedRoundStartIndex, _agentMessages.length) 区间（失败轮残留）
  /// - 保留 [0, _failedRoundStartIndex) 即之前所有成功轮 + 失败轮的 user 消息
  /// - 同步删 DB（[AgentSessionPersistence.rewriteAgentMessagesInDb]，logTag=db_rewrite）
  /// - 调用 [_resumeAgentRun] 走 [NovelAgentService.resumeFromMessages] 续跑，
  ///   不 append user、不注入阅读上下文前缀（user 已经是 history 的一部分）。
  ///
  /// 运行中重试 = cancel 当前回合（落库 partial → finalize 错误 → _failedRoundStartIndex 被设置）
  /// → 砍除失败轮 → resumeFromMessages 续跑。
  Future<void> retryLastRound() async {
    // retry 入口（error 状态的重试按钮）此时 _isRunning 必然为 false
    // （_finalizeAgentResponse(error) 已跑、_pendingSegments 已清）。
    // 防御：若仍有残留 pending（状态错乱），落 partial 后再 retry。
    if (_pendingSegments.isNotEmpty) {
      await cancel();
    }

    final failedAt = _failedRoundStartIndex;
    if (failedAt == null) {
      LoggerService.instance.w(
        'ScenarioSession [$scenarioId] 拒绝重试：无失败轮记录',
        category: LogCategory.ai,
        tags: ['session', 'retry', 'no_failure', scenarioId],
      );
      _notifyStateError('当前没有可重试的失败轮次');
      return;
    }

    final removedCount = _agentMessages.length - failedAt;
    _agentMessages.removeRange(failedAt, _agentMessages.length);

    // 成功工具结果必须是完整 assistant(tool_calls) + tool 配对，不能以 tool
    // 消息直接结尾请求 LLM。保留该配对并追加继续提示，避免重跑成功工具。
    var continuationAdded = false;
    if (_agentMessages.isNotEmpty && _agentMessages.last.role == 'tool') {
      final continuation = ChatMessage(
        role: 'user',
        content: '上一轮工具已成功执行，请从未完成处继续，不要重复执行已成功工具。',
      );
      _agentMessages.add(continuation);
      continuationAdded = true;
    }

    LoggerService.instance.i(
      'ScenarioSession [$scenarioId] 重试：失败起点=$failedAt, '
      '删掉其后 $removedCount 条 (保留之前的成功 ReAct)',
      category: LogCategory.ai,
      tags: ['session', 'retry', scenarioId],
    );

    _state = _state.copyWith(
      messages: _uiMessages,
      streamingSegments: const [],
      error: null,
    );
    _notifyStateChanged();

    // 同步删 DB：删掉 failedAt 之后的所有消息
    await _persistence.rewriteAgentMessagesInDb(failedAt, logTag: 'db_rewrite');
    if (continuationAdded) {
      await _persistence.persistAgentMessage(_agentMessages.last);
    }

    // 在触发新一轮前清空失败标记，避免 resume 失败时 finalize 再次覆盖到已被砍掉的位置
    _failedRoundStartIndex = null;

    await _resumeAgentRun();
  }

  /// 重试单个工具调用 — 用新结果原地覆盖旧 tool 消息（不触发新一轮 LLM 思考）。
  ///
  /// 调用入口：UI 在已结束工具卡片（completed / error / rejected）上点击「重试」。
  ///
  /// 行为契约：
  /// - name / arguments / toolCallId **完全不变**（assistant.toolCalls[i].id 关联的就是它）
  /// - 重新执行工具，结果经 [ToolResultFormatter] 截断为 `formatted.llm`，与
  ///   [AgentLoop._executeSingleTool] 落库路径完全一致——保证「用户看到 = LLM 看到」
  /// - 同步更新三处：内存 `_agentMessages`、UI `_state.messages`、DB `chat_messages.content`
  /// - select_novel / create_novel 重试成功后同步 `_currentNovel`（与正常 ToolCallEndEvent 一致）
  ///
  /// 边界：
  /// - 运行中先 [cancel] 落 partial（interrupt-then-act），保证内存与 DB 索引对齐
  /// - dispatch_subagent 不走本路径（UI 渲染 SubagentToolCard，根本不显示重试按钮）
  /// - webview_extract 场景工具不支持重试（页面 DOM 状态已不可知，重试无意义）
  Future<void> retryToolCall(String toolCallId) async {
    final token = CancellationToken();
    _runCancellationToken = token;
    if (token.isCancelled) return;
    // 阶段一：防御取消。retry 入口此时 _isRunning 必然为 false（工具卡片重试
    // 按钮仅在非 loading 完成态显示）；若有残留 pending，落 partial 后再操作。
    if (_pendingSegments.isNotEmpty) {
      await cancel();
    }

    final sid = _sessionId;
    if (sid == null) {
      LoggerService.instance.w(
        'ScenarioSession [$scenarioId] 拒绝重试工具：无 sessionId',
        category: LogCategory.ai,
        tags: ['session', 'retry_tool', 'no_session', scenarioId],
      );
      _notifyStateError('当前会话未保存，无法重试');
      return;
    }

    // 阶段二：倒查目标（assistant 上的 toolCall + 紧随其后的 tool 消息）
    final located = _locateRetryToolCall(toolCallId);
    if (located == null) {
      LoggerService.instance.w(
        'ScenarioSession [$scenarioId] 重试失败：找不到 toolCallId=$toolCallId',
        category: LogCategory.ai,
        tags: ['session', 'retry_tool', 'not_found', scenarioId],
      );
      _notifyStateError('找不到该工具调用');
      return;
    }
    final toolName = located.toolName;
    final toolIdx = located.toolIdx;
    if (toolIdx == null) {
      LoggerService.instance.w(
        'ScenarioSession [$scenarioId] 重试失败：toolCallId=$toolCallId 无对应 tool 消息',
        category: LogCategory.ai,
        tags: ['session', 'retry_tool', 'no_tool_msg', scenarioId],
      );
      _notifyStateError('该工具调用没有结果可替换');
      return;
    }
    // 防御：dispatch_subagent 不走本路径
    if (toolName == 'dispatch_subagent') {
      LoggerService.instance.w(
        'ScenarioSession [$scenarioId] 拒绝重试 dispatch_subagent',
        category: LogCategory.ai,
        tags: ['session', 'retry_tool', 'subagent_rejected', scenarioId],
      );
      return;
    }
    // 防御：ask_user 不走本路径——历史提问没有"重问用户"的意义
    // （用户当轮已答过或已取消，重新提问只会插入一条孤儿 tool 消息）
    if (toolName == 'ask_user') {
      LoggerService.instance.w(
        'ScenarioSession [$scenarioId] 拒绝重试 ask_user',
        category: LogCategory.ai,
        tags: ['session', 'retry_tool', 'ask_user_rejected', scenarioId],
      );
      return;
    }
    // 防御：webview_extract 场景工具不支持重试
    if (scenarioId == ScenarioIds.webviewExtract) {
      LoggerService.instance.w(
        'ScenarioSession [$scenarioId] 拒绝重试 webview_extract 工具 $toolName',
        category: LogCategory.ai,
        tags: ['session', 'retry_tool', 'webview_rejected', scenarioId],
      );
      _notifyStateError('网页提取工具依赖当前页面状态，无法重试');
      return;
    }
    // 防御：text_game 场景工具不支持重试——重试路径以 WritingScenario 重建
    // 执行器，游戏工具不在其工具面，会把消息改写成 unknown_tool 污染剧情
    if (scenarioId == ScenarioIds.textGame) {
      LoggerService.instance.w(
        'ScenarioSession [$scenarioId] 拒绝重试 text_game 工具 $toolName',
        category: LogCategory.ai,
        tags: ['session', 'retry_tool', 'text_game_rejected', scenarioId],
      );
      _notifyStateError('文字游戏工具不支持重试');
      return;
    }

    // 防御：非幂等工具可能第一次已写库成功，禁止无幂等键直接重放。
    if (!ToolRetryPolicy.canRetry(toolName)) {
      _notifyStateError(ToolRetryPolicy.rejectionMessage(toolName));
      return;
    }

    // 从 DB 取该 tool 消息的主键 id（内存 ChatMessage 不带 id）
    final persisted = await _resolveRetryMessageId(sid, toolIdx);
    if (persisted == null || token.isCancelled) return;

    // 阶段三：重建执行（含"重试工具"日志 + 重跑 + 截断 + 同步 _currentNovel）
    final newResultStr = await _reexecuteRetryTool(
        toolName, located.toolArgs, toolCallId, toolIdx,
        cancellationToken: token);
    if (newResultStr == null || token.isCancelled) return;

    // 阶段四：三处更新（内存真理源 / UI / DB）
    _applyRetryResult(
      toolIdx: toolIdx,
      toolCallId: toolCallId,
      newResultStr: newResultStr,
      repo: persisted.repo,
      messageId: persisted.messageId,
    );
  }

  /// retryToolCall 阶段二：从 _agentMessages 倒查目标工具调用。
  ///
  /// 返回 assistant（含该 toolCallId）上的 name/arguments + 紧随其后第一个
  /// role='tool' 且 toolCallId 匹配的消息索引。找不到 assistant → null；
  /// 找到 assistant 但没有 tool 结果消息 → toolIdx 为 null（与原内联逻辑一致）。
  ({String toolName, Map<String, dynamic> toolArgs, int? toolIdx})?
      _locateRetryToolCall(String toolCallId) {
    for (var i = _agentMessages.length - 1; i >= 0; i--) {
      final m = _agentMessages[i];
      final calls = m.toolCalls ?? const <ToolCall>[];
      final hit = calls.where((c) => c.id == toolCallId).firstOrNull;
      if (hit != null) {
        // tool 消息紧跟在 assistant 之后，找第一个 role='tool' && toolCallId 匹配
        int? toolIdx;
        for (var j = i + 1; j < _agentMessages.length; j++) {
          final tm = _agentMessages[j];
          if (tm.role == 'tool' && tm.toolCallId == toolCallId) {
            toolIdx = j;
            break;
          }
          if (tm.role == 'assistant' || tm.role == 'user') break;
        }
        return (toolName: hit.name, toolArgs: hit.arguments, toolIdx: toolIdx);
      }
    }
    return null;
  }

  /// retryToolCall 阶段二收尾：取该 tool 消息的 DB 主键 id。
  ///
  /// 返回 repo（阶段四落库复用同一实例）+ messageId；会话记录与内存不一致
  /// （toolIdx 越界）时提示并返回 null。
  Future<({ChatSessionRepository repo, int? messageId})?>
      _resolveRetryMessageId(
    int sid,
    int toolIdx,
  ) async {
    final repo = _ref.read(chatSessionRepositoryProvider);
    final records = await repo.listMessages(sid);
    if (toolIdx >= records.length) {
      _notifyStateError('会话记录与内存不一致，无法重试');
      return null;
    }
    return (repo: repo, messageId: records[toolIdx].id);
  }

  /// retryToolCall 阶段三：重建执行。
  ///
  /// 仅支持 writing 场景：直接构造 WritingScenario（构造零成本、无 WebView 池
  /// 副作用），复用 select_novel / create_novel / patch_memory 的后置 hook。
  /// 结果经 [ToolResultFormatter] 截断为 formatted.llm（与 AgentLoop 的落库路径
  /// 一致）；select_novel / create_novel 重试成功后同步 _currentNovel（与
  /// ToolCallEndEvent 一致）。失败已记日志 + 提示 UI，返回 null。
  Future<String?> _reexecuteRetryTool(
    String toolName,
    Map<String, dynamic> toolArgs,
    String toolCallId,
    int toolIdx, {
    required CancellationToken cancellationToken,
  }) async {
    LoggerService.instance.i(
      'ScenarioSession [$scenarioId] 重试工具: $toolName (toolCallId=$toolCallId, toolIdx=$toolIdx)',
      category: LogCategory.ai,
      tags: ['session', 'retry_tool', scenarioId, toolName],
    );
    try {
      final context =
          await _buildScenarioContext(cancellationToken: cancellationToken);
      if (cancellationToken.isCancelled) return null;
      final scenario =
          await AgentScenarioFactory(_ref).build(scenarioId, context);
      if (cancellationToken.isCancelled) {
        await scenario.cleanup();
        return null;
      }
      String rawResult;
      try {
        rawResult = await scenario.executeTool(
          toolName,
          Map<String, dynamic>.from(toolArgs),
          toolCallId: toolCallId,
        );
      } finally {
        await scenario.cleanup();
      }
      if (cancellationToken.isCancelled) return null;

      // 纯文本工具（章节正文）保持原样；JSON 错误绝不覆盖原本成功的 tool
      // 消息。其它工具结果仍按 AgentLoop 同款截断/格式化。
      Map<String, dynamic>? decoded;
      try {
        final value = jsonDecode(rawResult);
        if (value is Map<String, dynamic>) decoded = value;
      } catch (_) {
        // 纯文本或损坏 JSON：按原路径处理。
      }
      if (decoded?['error'] != null) {
        _notifyStateError('重试失败: ${decoded!['message'] ?? decoded['error']}');
        return null;
      }
      if (toolName == 'read_chapter_content' && decoded == null) {
        return rawResult;
      }
      final result = decoded ?? <String, dynamic>{'raw': rawResult};
      final formatted = ToolResultFormatter(maxChars: 50000).format(result);

      if (toolName == 'select_novel' || toolName == 'create_novel') {
        _handleSelectNovelFromResult(rawResult);
      }
      if (toolName == 'create_side_story') {
        _handleSideStoryFromResult(rawResult);
      }
      return formatted.llm;
    } catch (e, st) {
      LoggerService.instance.e(
        'ScenarioSession [$scenarioId] 重试工具 $toolName 失败: $e',
        stackTrace: st.toString(),
        category: LogCategory.ai,
        tags: ['session', 'retry_tool', 'exec_failed', scenarioId],
      );
      _notifyStateError('重试失败: $e');
      return null;
    }
  }

  /// retryToolCall 阶段四：三处同步更新。
  ///
  /// 1) 内存真理源：原地覆盖旧 tool 消息（name/arguments/toolCallId 不变）
  /// 2) UI：刷新消息投影（用户看到 = LLM 将看到的 content），并清空失败标记
  ///    （避免后续 retryLastRound 误砍 retry 过的消息）
  /// 3) DB：updateMessageContent（LLM 下次 hydrate 看到的 = 用户看到的），
  ///    fire-and-forget，失败仅记日志、UI 已更新结果保持不变
  void _applyRetryResult({
    required int toolIdx,
    required String toolCallId,
    required String newResultStr,
    required ChatSessionRepository repo,
    required int? messageId,
  }) {
    _agentMessages[toolIdx] = ChatMessage(
      role: 'tool',
      content: newResultStr,
      toolCallId: toolCallId,
    );

    _state = _state.copyWith(
      messages: _uiMessages,
      streamingSegments: const [],
    );
    _failedRoundStartIndex = null;
    _notifyStateChanged();

    if (messageId != null) {
      // 落库失败抛异常会被 fire-and-forget 吞掉变成 unhandled async error；
      // 这里显式 catch 仅记录日志，UI 已更新结果保持不变。
      // 返回 0 让 catchError 与原返回类型 Future<int> 保持一致。
      unawaited(repo
          .updateMessageContent(messageId, newResultStr)
          .catchError((Object e, StackTrace st) {
        LoggerService.instance.e(
          'ScenarioSession [$scenarioId] 重写后落库失败: '
          'messageId=$messageId - $e',
          stackTrace: st.toString(),
          category: LogCategory.ai,
          tags: ['session', 'persist', 'failed', scenarioId],
        );
        return 0;
      }));
    }
  }
}
