/// ScenarioSession 的事件流与消息链单元（part of scenario_session.dart）
///
/// 同库 mixin：方法体引用的 `_pendingSegments` / `_state` / `_agentMessages`
/// 等私有成员由应用方 [ScenarioSession] 提供（同库可见）。抽成单元仅为组织性
/// 拆分：把「事件订阅/runId 隔离 → 事件分发 → _pendingSegments → 消息链
/// finalize → 落库」这条链路的全部处理集中在一个文件里读，便于核对 AgentLoop
/// 库头声明的消息链四方同步不变量（新增事件分支请落在这里）。
part of 'scenario_session.dart';

mixin ScenarioSessionMessageChain on ScenarioSessionCompaction {
  // 应用方（ScenarioSession）提供的依赖——本单元的全部外部接触面：
  // 事件路由读写的待定稿段、状态镜像、消息链、持久化与运行态标记。
  List<AgentChatSegment> get _pendingSegments;
  @override
  AgentChatState get _state;
  @override
  set _state(AgentChatState value);
  @override
  List<ChatMessage> get _agentMessages;
  @override
  List<AgentChatMessage> get _uiMessages;
  @override
  AgentSessionPersistence get _persistence;
  bool get _isTokenCancelled;
  set _isTokenCancelled(bool value);
  set _failedRoundStartIndex(int? value);
  set _isRunning(bool value);
  set _lifecycle(SessionLifecycle value);
  StreamSubscription<AgentEvent>? get _agentSub;
  set _agentSub(StreamSubscription<AgentEvent>? value);
  String? get _activeRunId;
  set _activeRunId(String? value);
  int get _runSequence;
  set _runSequence(int value);
  Ref get _ref;
  @override
  String get scenarioId;
  int? get _sessionId;
  void _maybeCompleteRewriteCompleter({String? error});
  Future<CurrentNovel?> selectNovel(int novelId);
  void applySideStoryTarget(ActiveSideStoryWritingTarget target);
  Future<AgentScenarioContext> _buildScenarioContext(
      {CancellationToken? cancellationToken});
  CancellationToken? get _runCancellationToken;
  set _runCancellationToken(CancellationToken? value);
  void _notifyStateChanged();

  /// 启动一轮 agent run — 三处样板（[_beginAgentRun] / [_resumeAgentRun] /
  /// [ScenarioSession.startAnnotationRewrite]）的收敛点。
  ///
  /// 统一处理：cancel 老 [_agentSub] → 重新订阅全局事件流 → 组装 history →
  /// [_buildScenarioContext] → 调 service 启动 run。
  ///
  /// - [resume]=true：走 resumeFromMessages 续跑，_agentMessages 原样全量传给
  ///   loop（不 append user、不注入阅读上下文前缀，user 已是 history 的一部分）。
  /// - runId 可选；默认由本会话生成逐轮递增的隔离 id，所有主路径事件都打标。
  Future<void> _launchAgentRun({
    required bool resume,
    String? userInput,
    String? runId,
  }) async {
    final token = _runCancellationToken ??= CancellationToken();
    if (token.isCancelled) return;
    final agentService = _ref.read(novelAgentServiceProvider);
    // 每轮主 Agent run 都使用独立 id；text_game 游玩页通过 activeRunId
    // 动态读取，不再依赖 sessionId，取消后重发也不会接收旧 run 的事件。
    final effectiveRunId =
        runId ?? '$scenarioId:${_sessionId ?? 'pending'}:${++_runSequence}';
    _activeRunId = effectiveRunId;
    await _agentSub?.cancel();
    if (token.isCancelled) return;
    _agentSub = agentService.events.listen(_handleAgentEvent);

    // history 组装：resume 原样传全量；新建 run 去掉末尾的 user（由 service append）
    final history = List<ChatMessage>.from(_agentMessages);
    if (!resume && history.isNotEmpty && history.last.role == 'user') {
      history.removeLast();
    }

    final scenarioContext =
        await _buildScenarioContext(cancellationToken: token);
    if (token.isCancelled) {
      _activeRunId = null;
      return;
    }

    if (resume) {
      await agentService.resumeFromMessages(
        scenarioId: scenarioId,
        initialMessages: history,
        scenarioContext: scenarioContext,
        runId: effectiveRunId,
      );
    } else {
      await agentService.sendMessage(
        userInput: userInput!,
        history: history,
        scenarioId: scenarioId,
        scenarioContext: scenarioContext,
        runId: effectiveRunId,
      );
    }
  }

  /// 运行 Agent — 订阅全局 AgentService 的事件流
  Future<void> _runAgent(String userInput) async {
    await _launchAgentRun(resume: false, userInput: userInput);
  }

  void _handleAgentEvent(AgentEvent event) {
    if (!shouldMainSessionHandleEvent(event, _activeRunId)) {
      return; // 子 Agent、其它场景或已取消 run 的迟到事件
    }
    switch (event) {
      case TextDeltaEvent e:
        if (_pendingSegments.isNotEmpty &&
            _pendingSegments.last is TextSegment) {
          final idx = _pendingSegments.length - 1;
          final last = _pendingSegments[idx] as TextSegment;
          _pendingSegments[idx] = TextSegment(last.content + e.text);
        } else {
          _pendingSegments.add(TextSegment(e.text));
        }
        _state = _state.copyWith(
          streamingSegments:
              List<AgentChatSegment>.unmodifiable(_pendingSegments),
        );

      case ToolCallStartEvent e:
        final call = AgentToolCall(
          id: e.toolCallId,
          name: e.name,
          arguments: e.args,
          status: AgentToolStatus.running,
        );
        _pendingSegments.add(ToolCallSegment(call));
        _state = _state.copyWith(
          streamingSegments:
              List<AgentChatSegment>.unmodifiable(_pendingSegments),
        );

      case ToolCallEndEvent e:
        final idx = _pendingSegments.indexWhere(
          (s) => s is ToolCallSegment && s.call.id == e.toolCallId,
        );
        if (idx >= 0) {
          final old = (_pendingSegments[idx] as ToolCallSegment).call;
          _pendingSegments[idx] = ToolCallSegment(old.copyWith(
            status:
                e.success ? AgentToolStatus.completed : AgentToolStatus.error,
            // 落库用 fullResult（完整原始），UI 展示也用 fullResult（信息更全）
            result: e.fullResult ?? e.result,
            // 工具结束：清空 running 期间的瞬时进度，避免 completed 后残留旧字数
            clearProgress: true,
          ));
        }
        if (e.success &&
            (e.name == 'select_novel' || e.name == 'create_novel')) {
          _handleSelectNovelFromResult(e.result);
        }
        if (e.success && e.name == 'create_side_story') {
          _handleSideStoryFromResult(e.fullResult ?? e.result);
        }
        _state = _state.copyWith(
          streamingSegments:
              List<AgentChatSegment>.unmodifiable(_pendingSegments),
        );

      case ToolProgressEvent e:
        // 流式生成中：更新对应 running 态工具卡片的已生成字符数
        final idx = _pendingSegments.indexWhere(
            (s) => s is ToolCallSegment && s.call.id == e.toolCallId);
        if (idx >= 0) {
          final old = (_pendingSegments[idx] as ToolCallSegment).call;
          // 防乱序：进度事件可能晚于 end 到达，仅更新仍处于 running 态的卡片
          if (old.status == AgentToolStatus.running) {
            _pendingSegments[idx] =
                ToolCallSegment(old.copyWith(progressChars: e.generatedChars));
            _state = _state.copyWith(
              streamingSegments:
                  List<AgentChatSegment>.unmodifiable(_pendingSegments),
            );
          }
        }

      case DraftDiscardedEvent e:
        // 【后悔重置】：清掉被撤回的待定稿段——它们已被 loop 从消息链
        // 移除，若不清，回合收尾 finalize 时会汇总写回 _agentMessages/DB，
        // "撤回"失效（玩家会看到作废内容）。
        if (_pendingSegments.isNotEmpty) {
          final ids = e.toolCallIds.toSet();
          _pendingSegments.removeWhere(
            (s) => s is ToolCallSegment && ids.contains(s.call.id),
          );
          _state = _state.copyWith(
            streamingSegments:
                List<AgentChatSegment>.unmodifiable(_pendingSegments),
          );
        }

      case ReasoningDeltaEvent():
        // No-op：思维链仅服务文字游戏"GM 思考"开关（游玩页自订阅事件流），
        // 不落库不进消息链，通用聊天不展示。
        break;

      case CompactionEvent e:
        _handleCompaction(e);

      case AgentDoneEvent _:
        _failedRoundStartIndex = null;
        if (_isTokenCancelled && _pendingSegments.isNotEmpty) {
          _finalizeAgentResponse(partial: true);
        } else {
          _finalizeAgentResponse();
        }
        _isTokenCancelled = false;
        _maybeCompleteRewriteCompleter();

      case AgentErrorEvent e:
        _finalizeAgentResponse(error: e.error, errorKind: e.errorKind);
        _maybeCompleteRewriteCompleter(error: e.error);

      case InjectedUserInputEvent e:
        // 运行中补充消息的 UI 计数 +1。
        // 文本本身已由 sendMessage running 分支 append 到 _agentMessages 并落库，
        // service.injectUserMessage 已把它投到 loop 待 drain 队列；
        // 此处仅更新计数让 UI 展示"已补充 N 条"。不重复 add _agentMessages。
        //
        // 二次过滤：events 是 broadcast 流，多 ScenarioSession 都监听；
        // 只把本 scenario 的 inject 计入本 session（runId 已被
        // shouldMainSessionHandleEvent 放行，这里按 scenarioId 再卡一道）。
        if (e.scenarioId != null && e.scenarioId != scenarioId) break;
        _state = _state.copyWith(
          supplementaryCount: _state.supplementaryCount + 1,
        );

      case RetryEvent e:
        // 回合级网络重试：本轮流式已 emit 的 partial 文本作废（重试后 LLM
        // 会重新输出完整版）。从 _pendingSegments 末尾 TextSegment 砍掉
        // e.emittedChars 个字符，避免两段文本拼接进同一 assistant 消息。
        _truncatePendingText(e.emittedChars);
        _state = _state.copyWith(
          streamingSegments:
              List<AgentChatSegment>.unmodifiable(_pendingSegments),
        );
    }
    _notifyStateChanged();
  }

  /// 完成 Agent 响应 — 把 _pendingSegments 重建为 agent messages 并落库
  ///
  /// 重建规则（一个回合可能含多段 assistant/tool 交替）：
  /// - TextSegment 累积为当前 assistant 的 content
  /// - ToolCallSegment 触发 flush 当前 assistant（含已累积 toolCalls）+ 追加 tool 消息
  /// - [partial]=true（用户取消）时，running 状态的 tool_call 不追加 tool 消息
  void _finalizeAgentResponse(
      {String? error, bool partial = false, AgentErrorKind? errorKind}) {
    int? failedRoundBaseIndex;
    if (error != null) {
      LoggerService.instance.e(
        'ScenarioSession [$scenarioId] Agent 错误: $error',
        category: LogCategory.ai,
        tags: ['session', 'agent-error', scenarioId],
      );
      // 先记录失败轮基底；最终起点在 newMessages 构建后按最后一个成功工具
      // 的结果位置收窄，避免把同轮已成功工具链一起砍掉。
      int lastUserIdx = -1;
      for (int i = _agentMessages.length - 1; i >= 0; i--) {
        if (_agentMessages[i].role == 'user') {
          lastUserIdx = i;
          break;
        }
      }
      failedRoundBaseIndex = lastUserIdx >= 0 ? lastUserIdx + 1 : null;
    }

    final newMessages = <ChatMessage>[];
    var lastSuccessfulToolEnd = 0;
    var pendingText = StringBuffer();
    var pendingToolCalls = <ToolCall>[];

    void flushAssistant() {
      final hasText = pendingText.isNotEmpty;
      final hasCalls = pendingToolCalls.isNotEmpty;
      if (!hasText && !hasCalls) return;
      newMessages.add(ChatMessage(
        role: 'assistant',
        content: hasText ? pendingText.toString() : null,
        toolCalls: hasCalls ? List<ToolCall>.from(pendingToolCalls) : null,
      ));
      pendingText = StringBuffer();
      pendingToolCalls = [];
    }

    for (final seg in _pendingSegments) {
      if (seg is TextSegment) {
        pendingText.write(seg.content);
      } else if (seg is ToolCallSegment) {
        final call = seg.call;
        pendingToolCalls.add(ToolCall(
          id: call.id,
          name: call.name,
          arguments: call.arguments,
        ));
        flushAssistant();
        if (call.status == AgentToolStatus.completed ||
            call.status == AgentToolStatus.error) {
          newMessages.add(ChatMessage(
            role: 'tool',
            content: call.result ?? '',
            toolCallId: call.id,
          ));
          if (call.status == AgentToolStatus.completed) {
            lastSuccessfulToolEnd = newMessages.length;
          }
        } else {
          // 取消/中断时 running 工具没有真实结果。必须补一条配对 tool
          // 消息，否则下一轮历史含孤立 assistant.tool_calls，严格网关直接 400。
          newMessages.add(ChatMessage(
            role: 'tool',
            content: jsonEncode({
              'error': 'tool_execution_aborted',
              'message': '工具执行已取消，未产生结果',
              'toolCallId': call.id,
            }),
            toolCallId: call.id,
          ));
        }
      }
    }
    flushAssistant();

    if (error != null) {
      _failedRoundStartIndex = failedRoundBaseIndex == null
          ? null
          : failedRoundBaseIndex + lastSuccessfulToolEnd;
    }
    _agentMessages.addAll(newMessages);

    _state = _state.copyWith(
      messages: _uiMessages,
      isLoading: false,
      streamingSegments: const [],
      error: error,
      errorKind: errorKind,
    );
    _pendingSegments.clear();
    _isRunning = false;
    _activeRunId = null;
    _agentSub?.cancel();
    _agentSub = null;
    _lifecycle = SessionLifecycle.idle;
    _notifyStateChanged();

    if (newMessages.isNotEmpty) {
      unawaited(
          _persistence.persistAgentMessages(newMessages, partial: partial));
    }
  }

  /// 从 _pendingSegments 末尾 TextSegment 砍掉 [chars] 个字符。
  ///
  /// RetryEvent 消费用：回合重试时丢弃本轮已作废的 partial 流式文本。
  /// 与 TextDeltaEvent 的追加规则对称——本轮 partial 一定累积在末尾
  /// TextSegment（可能与之前轮次的完整文本同段，如场景注入钩子后的下一轮
  /// 失败），故按字符数精确截断而非整段删除。剩余为空则移除该段。
  void _truncatePendingText(int chars) {
    if (chars <= 0 || _pendingSegments.isEmpty) return;
    final last = _pendingSegments.last;
    if (last is! TextSegment) return; // 本轮无 TextDelta（chars 应为 0），防御
    final remaining = last.content.length - chars;
    if (remaining > 0) {
      _pendingSegments[_pendingSegments.length - 1] =
          TextSegment(last.content.substring(0, remaining));
    } else {
      _pendingSegments.removeLast();
    }
  }

  /// 解析 select_novel / create_novel 工具返回的 JSON，自动同步 currentNovel
  void _handleSelectNovelFromResult(String? result) {
    if (result == null) return;
    try {
      final parsed = jsonDecode(result) as Map<String, dynamic>;
      if (parsed['success'] != true) return;
      final novelId = parsed['novelId'] as int?;
      if (novelId == null) return;
      selectNovel(novelId);
    } catch (e) {
      LoggerService.instance.e(
        'ScenarioSession [$scenarioId] 解析 select_novel 结果失败: $result',
        category: LogCategory.ai,
        tags: ['session', 'select_novel', 'parse_failed', scenarioId],
      );
    }
  }

  /// 解析 create_side_story 工具返回的 JSON，记录番外写入目标
  /// （save_side_story_chapter 落库定位；仿 _handleSelectNovelFromResult）
  void _handleSideStoryFromResult(String? result) {
    if (result == null) return;
    try {
      final parsed = jsonDecode(result) as Map<String, dynamic>;
      if (parsed['success'] != true) return;
      final id = parsed['sideStoryId'];
      final url = parsed['sideStoryUrl'] as String?;
      final title = parsed['sideStoryTitle'] as String?;
      if (id is! int || url == null || title == null) return;
      applySideStoryTarget(ActiveSideStoryWritingTarget(
        novelId: id,
        novelUrl: url,
        title: title,
        anchorChapterTitle: parsed['anchorChapterTitle']?.toString(),
      ));
      LoggerService.instance.i(
        'ScenarioSession [$scenarioId] 定位番外写入目标: "$title" (id=$id)',
        category: LogCategory.ai,
        tags: ['session', 'side-story', 'target_set', scenarioId],
      );
    } catch (e) {
      LoggerService.instance.e(
        'ScenarioSession [$scenarioId] 解析 create_side_story 结果失败: $result',
        category: LogCategory.ai,
        tags: ['session', 'side-story', 'parse_failed', scenarioId],
      );
    }
  }
}
