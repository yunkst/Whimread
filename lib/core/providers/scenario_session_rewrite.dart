/// ScenarioSession 的标注重写单元（part of scenario_session.dart）
///
/// 职责：启动按标注重写章节（[startAnnotationRewrite]）并计算
/// [AnnotationRewriteOutcome]。后者由事件收尾 / cancel / dispose 路径一次性
/// 填充 rewrite completer，供阅读页决定是否清理章节标注。
part of 'scenario_session.dart';

mixin ScenarioSessionAnnotationRewrite
    on ScenarioSessionMessageChain, ScenarioSessionHistory {
  // 应用方（ScenarioSession）提供的依赖——本单元的全部外部接触面：
  @override
  String get scenarioId;
  @override
  int? get _sessionId;
  @override
  bool get _isRunning;
  @override
  set _isRunning(bool value);
  @override
  set _isTokenCancelled(bool value);
  @override
  CancellationToken? get _runCancellationToken;
  @override
  set _runCancellationToken(CancellationToken? value);
  @override
  List<AgentChatSegment> get _pendingSegments;
  @override
  List<ChatMessage> get _agentMessages;
  @override
  List<AgentChatMessage> get _uiMessages;
  @override
  AgentChatState get _state;
  @override
  set _state(AgentChatState value);
  @override
  AgentSessionPersistence get _persistence;
  @override
  set _activeSideStory(ActiveSideStoryWritingTarget? value);
  @override
  set _lifecycle(SessionLifecycle value);
  int? get _rewriteStartAgentIndex;
  set _rewriteStartAgentIndex(int? value);
  Completer<AnnotationRewriteOutcome>? get _rewriteCompleter;
  set _rewriteCompleter(Completer<AnnotationRewriteOutcome>? value);
  set _pendingRewriteTarget(AnnotationRewriteTarget? value);
  @override
  void _notifyStateChanged();

  /// 启动按标注重写章节（仅 annotation_rewrite 场景使用）。
  ///
  /// 与 [ScenarioSession.sendMessage] 的差异：
  /// - 用户消息由调用方决定（带标注列表），不调 buildUserContextPrefix 注入阅读上下文，
  ///   避免 system prompt 与 user 输入语义错位。
  /// - AgentScenarioContext 携带 [_pendingRewriteTarget]，factory 据此构造
  ///   [AnnotationRewriteScenario] 把工具锁死在目标章节上。
  /// - 每轮 runId 由会话逐轮生成，所有事件打标；取消后旧 run 的迟到事件
  ///   不会进入新回合。
  /// - 返回 [AnnotationRewriteOutcome]：调用方据此决定是否清理章节标注
  ///   （成功 → 清；失败 → 保留以便重试）。
  ///
  /// 完成时机：返回前确保 _handleAgentEvent 已把 AgentDoneEvent / AgentErrorEvent
  /// 消费完毕（finalize 已把 tool 结果并入 _agentMessages），[_rewriteCompleter]
  /// 在 finalize/cancel/error 路径完成后填充 outcome，await 拿到时 _agentMessages
  /// 已是最终状态，可直接扫描本轮成功 update 次数。
  Future<AnnotationRewriteOutcome> startAnnotationRewrite({
    required String novelUrl,
    required String novelTitle,
    required String chapterUrl,
    required String chapterTitle,
    required int lockedPosition,
    required List<ParagraphAnnotation> annotations,
  }) async {
    if (scenarioId != ScenarioIds.annotationRewrite) {
      throw StateError(
          'startAnnotationRewrite 只能在 annotation_rewrite 场景的 session 上调用，当前 scenarioId=$scenarioId');
    }
    if (_isRunning) {
      throw StateError('session已已有 agent 在运行，请等待完成或取消后再试');
    }

    // 每次改写都是干净开始：清空上一轮历史（内存 + DB），改写会话不积压上下文，
    // 上一轮的章节内容/标注不进入本轮 LLM。顺序有讲究：
    // 1) 先清 DB（此后任何 hydrate 都只能读到空）
    // 2) 再 _ensureSessionId（冷启动 hydrate 读到的必然是空）
    // 3) 最后清内存（兜底掉与 get() 冷启动 hydrateFromRecentIfNeeded
    //    并发竞态时 hydrate 带回的旧消息——其赋值必然发生在本次清空之前）
    // 不走 clearConversation()：它对 DB 清理是 fire-and-forget，无法保证先于 hydrate。
    await _persistence.clearMessagesFromDb();
    await _ensureSessionId();
    _pendingSegments.clear();
    _agentMessages.clear();
    _activeSideStory = null;
    _state = _state.copyWith(
      messages: const [],
      isLoading: false,
      streamingSegments: const [],
      error: null,
    );
    _notifyStateChanged();

    final target = AnnotationRewriteTarget(
      novelUrl: novelUrl,
      novelTitle: novelTitle,
      chapterUrl: chapterUrl,
      chapterTitle: chapterTitle,
      lockedPosition: lockedPosition,
      annotations: annotations,
    );
    _pendingRewriteTarget = target;

    final annText = annotations
        .map((a) =>
            '- 第 ${a.paragraphIndex + 1} 段（"${a.paragraphPreview}"）：${a.content}')
        .join('\n');
    final userContent = '按标注改写《$chapterTitle》（共 ${annotations.length} 条标注）：\n'
        '$annText\n'
        '\n'
        '先 read_chapter_content 读取全文；规划需要联动的修改范围（标注可能牵动上下文与章节走向）；'
        '逐段 update_chapter_content 替换；完成后简短总结结束。';

    final userMsg = ChatMessage(role: 'user', content: userContent);
    _agentMessages.add(userMsg);
    _rewriteStartAgentIndex = _agentMessages.length - 1;
    _state = _state.copyWith(
      messages: _uiMessages,
      isLoading: true,
      streamingSegments: const [],
      error: null,
    );
    _notifyStateChanged();
    await _persistence.persistAgentMessage(userMsg);

    final completer = Completer<AnnotationRewriteOutcome>();
    _rewriteCompleter = completer;

    _runCancellationToken = CancellationToken();
    _isTokenCancelled = false;
    _lifecycle = SessionLifecycle.active;
    _isRunning = true;
    _pendingSegments.clear();

    LoggerService.instance.i(
      'ScenarioSession [$scenarioId] 启动标注重写: chapter=$chapterTitle '
      'annotations=${annotations.length} position=$lockedPosition sessionId=$_sessionId',
      category: LogCategory.ai,
      tags: ['session', 'rewrite', 'start', scenarioId],
    );

    try {
      await _launchAgentRun(
        resume: false,
        userInput: userContent,
      );
    } catch (e, st) {
      LoggerService.instance.e(
        'ScenarioSession [$scenarioId] 标注重写异常: $e',
        stackTrace: st.toString(),
        category: LogCategory.ai,
        tags: ['session', 'rewrite', 'exception', scenarioId],
      );
      _finalizeAgentResponse(error: '改写异常: $e');
      _maybeCompleteRewriteCompleter(error: '改写异常: $e');
    }

    // 等待 finalize 把工具结果并入 _agentMessages（completer 在 AgentDoneEvent /
    // AgentErrorEvent / cancel 路径完成后填充）。
    return await completer.future;
  }

  /// finalize / cancel / 异常路径完成后填充 [_rewriteCompleter]（一次性）。
  ///
  /// [error] 非空时整轮视为失败；为空时按本轮 _agentMessages 内的成功
  /// update_chapter_content 工具调用次数判定 success。
  @override
  void _maybeCompleteRewriteCompleter({String? error}) {
    final completer = _rewriteCompleter;
    if (completer == null || completer.isCompleted) return;
    _rewriteCompleter = null;
    _pendingRewriteTarget = null;

    final outcome = _computeAnnotationRewriteOutcome(error: error);
    LoggerService.instance.i(
      'ScenarioSession [$scenarioId] 标注重写完成: success=${outcome.success} '
      'updateCount=${outcome.updateCount}${outcome.error != null ? ' error=${outcome.error}' : ''}',
      category: LogCategory.ai,
      tags: ['session', 'rewrite', 'done', scenarioId],
    );
    completer.complete(outcome);
  }

  /// 从本轮 agent 消息扫描成功 update_chapter_content 次数。
  ///
  /// - [error] 非空 → 失败（返回 failure）
  /// - 遍历 [_rewriteStartAgentIndex, _agentMessages.length)：
  ///   - assistant 含 toolCalls name=='update_chapter_content'
  ///   - 紧跟其后的 tool 消息 content 解析为 JSON，success==true 视为成功
  /// - 最终 success = error==null && updateCount>0
  AnnotationRewriteOutcome _computeAnnotationRewriteOutcome({String? error}) {
    final startIdx = _rewriteStartAgentIndex;
    _rewriteStartAgentIndex = null;
    return _computeAnnotationRewriteOutcomeFromMessages(
      agentMessages: _agentMessages,
      startIdx: startIdx,
      error: error,
    );
  }
}

/// 纯函数：从 [startIdx, agentMessages.length) 扫描成功
/// update_chapter_content 次数并计算标注重写结果。
///
/// - [error] 非空 → 失败（返回 failure）
/// - assistant 含 toolCalls name=='update_chapter_content'
/// - 紧跟其后的 tool 消息 content 解析为 JSON，success==true 视为成功
/// - 最终 success = error==null && updateCount>0
AnnotationRewriteOutcome _computeAnnotationRewriteOutcomeFromMessages({
  required List<ChatMessage> agentMessages,
  required int? startIdx,
  String? error,
}) {
  if (error != null) {
    return AnnotationRewriteOutcome.failure(error);
  }
  if (startIdx == null) {
    return AnnotationRewriteOutcome.failure('未记录本轮起始索引');
  }

  var updateCount = 0;
  for (var i = startIdx; i < agentMessages.length; i++) {
    final m = agentMessages[i];
    if (m.role != 'assistant') continue;
    final calls = m.toolCalls;
    if (calls == null || calls.isEmpty) continue;
    for (final c in calls) {
      if (c.name != 'update_chapter_content') continue;
      // 找紧随的 tool result
      final toolMsg = _findToolResult(agentMessages, i, c.id);
      if (toolMsg == null) continue;
      try {
        final parsed =
            jsonDecode(toolMsg.content ?? '') as Map<String, dynamic>;
        if (parsed['success'] == true) updateCount++;
      } catch (_) {
        // 非 JSON 或解析失败 → 不计入成功
      }
    }
  }
  return AnnotationRewriteOutcome(
    success: updateCount > 0,
    updateCount: updateCount,
    error: updateCount == 0 ? '改写未产生任何写库动作' : null,
  );
}
