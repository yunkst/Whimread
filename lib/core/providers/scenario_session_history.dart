/// ScenarioSession 的会话历史与持久化桥接单元（part of scenario_session.dart）
///
/// 职责：hydrate / adoptSession / clearConversation / rollbackToMessage 等
/// 「DB ↔ 内存消息链/状态」桥接操作；DB 写入仍委托给协作类
/// [AgentSessionPersistence]，本单元只编排内存、状态与历史位置。
part of 'scenario_session.dart';

mixin ScenarioSessionHistory {
  // 应用方（ScenarioSession）提供的依赖——本单元的全部外部接触面：
  String get scenarioId;
  Ref get _ref;
  int? get _sessionId;
  set _sessionId(int? value);
  List<ChatMessage> get _agentMessages;
  List<AgentChatSegment> get _pendingSegments;
  List<AgentChatMessage> get _uiMessages;
  CurrentNovel? get _currentNovel;
  set _currentNovel(CurrentNovel? value);
  set _activeSideStory(ActiveSideStoryWritingTarget? value);
  AgentChatState get _state;
  set _state(AgentChatState value);
  set _lifecycle(SessionLifecycle value);
  bool get _isRunning;
  set _failedRoundStartIndex(int? value);
  AgentSessionPersistence get _persistence;
  Future<void> cancel();
  void _notifyStateChanged();

  /// 由 ScenarioSessionsNotifier 在 UI 切换 sessionId 时调用。仅在确实改变时清空并重新 hydrate。
  ///
  /// 同 scenario 切不同 sessionId 时必须中断老 agent——避免流式 segment
  /// 落进新 sessionId 的内存/DB 造成数据污染。cancel 时 _sessionId 仍是老的，
  /// partial 正确落库到老会话历史。
  /// 跨 scenario 切场景不杀 Agent（by design，UI 切的是另一个 ScenarioSession 实例）。
  Future<void> adoptSession(int? newSessionId) async {
    if (_sessionId == newSessionId) return;

    // 运行中切会话：先 cancel 老 agent，避免数据污染
    if (_isRunning) {
      LoggerService.instance.w(
        'ScenarioSession [$scenarioId] adoptSession 时中断老 agent, '
        'oldSessionId=$_sessionId → newSessionId=$newSessionId',
        category: LogCategory.ai,
        tags: ['session', 'adopt', 'interrupt', scenarioId],
      );
      await cancel();
    }

    LoggerService.instance.i(
      'ScenarioSession [$scenarioId] 切换 sessionId $_sessionId → $newSessionId',
      category: LogCategory.ai,
      tags: ['session', 'switch', scenarioId],
    );
    _sessionId = newSessionId;
    _pendingSegments.clear();
    _agentMessages.clear();
    _activeSideStory = null;
    _lifecycle = SessionLifecycle.fresh;

    // 小说上下文跟随会话走：从 DB 恢复目标会话持久化的 currentNovelId，
    // 而不是一律清空（切历史会话后 LLM 才知道原本书在写哪本）。
    // newSessionId == null 表示开启全新会话，无上下文可恢复，保持清空。
    CurrentNovel? restoredNovel;
    if (newSessionId != null) {
      try {
        final row = await _ref
            .read(chatSessionRepositoryProvider)
            .getSession(newSessionId);
        final novelId = row?.currentNovelId;
        if (novelId != null) {
          restoredNovel = await loadNovel(_ref, novelId);
        }
      } catch (e, st) {
        LoggerService.instance.e(
          'ScenarioSession [$scenarioId] adoptSession 恢复 currentNovel 失败: $e',
          stackTrace: st.toString(),
          category: LogCategory.ai,
          tags: ['session', 'adopt', 'novel', 'failed', scenarioId],
        );
      }
    }
    // 打开历史会话 = 切换工作上下文：恢复的小说同时写入全局选择，
    // 让「当前选择的小说」始终等于用户正在操作的会话的小说
    //（原 issue #24 的「恢复不写全局」决策已按新需求反转；
    // 工具读取仍走会话私有的 _currentNovel，全局仅作为 UI/选择状态）。
    _ref.read(currentNovelProvider.notifier).state = restoredNovel;
    _currentNovel = restoredNovel;
    _state = _state.copyWith(
      messages: const [],
      isLoading: false,
      streamingSegments: const [],
      error: null,
      currentNovel: restoredNovel,
      clearCurrentNovel: restoredNovel == null,
    );
    _notifyStateChanged();
  }

  /// 如果 _sessionId 不为空且 _agentMessages 为空，主动从 DB 加载。
  Future<void> hydrateIfNeeded() async {
    final sid = _sessionId;
    if (sid == null) return;
    if (_agentMessages.isNotEmpty) return;
    try {
      final repo = _ref.read(chatSessionRepositoryProvider);
      final session = await repo.getSession(sid);
      if (session == null) {
        LoggerService.instance.w(
          'ScenarioSession [$scenarioId] hydrate 失败：sessionId=$sid 不存在',
          category: LogCategory.ai,
          tags: ['session', 'hydrate', 'missing', scenarioId],
        );
        return;
      }
      final records = await repo.listMessages(sid);
      _agentMessages.clear();
      for (final r in records) {
        _agentMessages.add(r.toAgentMessage());
      }
      // 恢复小说上下文：内存已有值优先（用户可能在 fire-and-forget hydrate
      // 完成前刚选了书，不能被竞态抹掉）；否则从 DB 持久值恢复；
      // 两处都没有（从未选过 / 小说已删除）才清空。
      // loadNovel 的 await 期间用户/工具可能已调用 selectNovel 抢先改写
      // 内存，返回后必须再读一次内存、非空则保留（issue #22 双向守卫）。
      var novel = _currentNovel;
      if (novel == null && session.currentNovelId != null) {
        final restored = await loadNovel(_ref, session.currentNovelId!);
        novel = _currentNovel ?? restored;
        // 从 DB 恢复成功且未被并发选书抢占 → 全局选择跟随会话
        //（与 adoptSession 一致；identical 排除了"内存已有值"分支）
        if (identical(novel, restored)) {
          _ref.read(currentNovelProvider.notifier).state = novel;
        }
      }
      _currentNovel = novel;
      _state = _state.copyWith(
        messages: _uiMessages,
        currentNovel: novel,
        clearCurrentNovel: novel == null,
        scenarioDisplayName: _state.scenarioDisplayName,
      );
      LoggerService.instance.i(
        'ScenarioSession [$scenarioId] hydrate sessionId=$sid '
        '→ ${_agentMessages.length} 条 agent 消息, novel=${novel?.title ?? "无"}',
        category: LogCategory.ai,
        tags: ['session', 'hydrate', 'success', scenarioId],
      );
      _notifyStateChanged();
    } catch (e, st) {
      LoggerService.instance.e(
        'ScenarioSession [$scenarioId] hydrate 失败: $e',
        stackTrace: st.toString(),
        category: LogCategory.ai,
        tags: ['session', 'hydrate', 'failed', scenarioId],
      );
    }
  }

  /// 冷启动用：sessionId 未知时选最近 session 再 hydrate，找不到则保持空白等用户发消息。
  ///
  /// 注意：此路径只服务"刚进入 scenario 时展示上次聊到哪"的冷启动场景。
  /// 发消息路径走 [_ensureSessionId]，不复用最近 session，避免把新对话悄悄并入旧会话。
  Future<void> hydrateFromRecentIfNeeded() async {
    if (_sessionId != null) {
      await hydrateIfNeeded();
      return;
    }
    if (_agentMessages.isNotEmpty) return;
    try {
      final repo = _ref.read(chatSessionRepositoryProvider);
      final list = await repo.listSessionsByScenario(scenarioId, limit: 1);
      if (list.isEmpty) return;
      _sessionId = list.first.id;
      _ref.read(currentChatSessionIdProvider(scenarioId).notifier).state =
          _sessionId;
      LoggerService.instance.i(
        'ScenarioSession [$scenarioId] 复用最近 session id=$_sessionId',
        category: LogCategory.ai,
        tags: ['session', 'reuse', scenarioId],
      );
      await hydrateIfNeeded();
    } catch (e, st) {
      LoggerService.instance.e(
        'ScenarioSession [$scenarioId] hydrateFromRecentIfNeeded 失败: $e',
        stackTrace: st.toString(),
        category: LogCategory.ai,
        tags: ['session', 'hydrate_recent', 'failed', scenarioId],
      );
    }
  }

  /// 发消息用：已有 sessionId 则沿用，否则强制新建——绝不隐式复用"最近一个 session"。
  ///
  /// 设计原因：若发消息时复用 updatedAt 最近的 session，会把用户预期中的"新对话"
  /// 悄悄追加进上一段可能完全无关的旧会话（甚至跨小说上下文错位），违背用户直觉。
  /// 想继续旧对话请走历史列表显式切换。
  Future<void> _ensureSessionId() async {
    if (_sessionId != null) {
      await hydrateIfNeeded();
      return;
    }
    try {
      final repo = _ref.read(chatSessionRepositoryProvider);
      // 会话名 = 当前选中的小说（用户可随时手动重命名覆盖）
      final id = await repo.createSession(ChatSession(
        scenarioId: scenarioId,
        title: _currentNovel?.title ?? '',
        currentNovelId: _currentNovel?.id,
        currentNovelTitle: _currentNovel?.title,
      ));
      _sessionId = id;
      _ref.read(currentChatSessionIdProvider(scenarioId).notifier).state = id;
      LoggerService.instance.i(
        'ScenarioSession [$scenarioId] 发消息新建 session id=$id',
        category: LogCategory.ai,
        tags: ['session', 'create', 'send', scenarioId],
      );
    } catch (e, st) {
      LoggerService.instance.e(
        'ScenarioSession [$scenarioId] _ensureSessionId 失败: $e',
        stackTrace: st.toString(),
        category: LogCategory.ai,
        tags: ['session', 'ensure_id', 'failed', scenarioId],
      );
    }
  }

  /// 清空对话（保留场景和小说上下文）
  ///
  /// 运行中清空：先清空内存（包括 _pendingSegments）→ 再 cancel。
  /// 此时 cancel 走 else 分支不落库残缺 partial，与"清空"语义一致。
  /// 不走 _interruptIfRunning()，因为该方法的语义是"先 cancel 落 partial"，
  /// 与本方法的"先清空，不留残缺"相反。
  Future<void> clearConversation() async {
    final wasRunning = _isRunning;
    LoggerService.instance.i(
      'ScenarioSession [$scenarioId] 清空对话 sessionId=$_sessionId (wasRunning=$wasRunning)',
      category: LogCategory.ai,
      tags: ['session', 'clear', scenarioId],
    );
    _pendingSegments.clear();
    _agentMessages.clear();
    _activeSideStory = null;

    _state = AgentChatState(
      scenarioId: scenarioId,
      scenarioDisplayName: _state.scenarioDisplayName,
      currentNovel: _currentNovel,
    );
    _notifyStateChanged();

    // 后台 cancel：因 _pendingSegments 已空，cancel 走 else 分支仅做状态重置，
    // 不会落库残缺 partial。放在 clearMessagesFromDb 之前保证最终 DB 状态 = 清空。
    if (wasRunning) {
      await cancel();
    }

    unawaited(_persistence.clearMessagesFromDb());
  }

  /// 回滚到指定 user 消息 — 删除该消息及之后的所有记录,
  /// 并通过 [contentCallback] 把该消息文本回传给 UI。
  ///
  /// [index] 指向 UI messages（AgentChatMessage）中的 user 消息。
  ///
  /// 运行中回滚 = cancel 当前回合（落库 partial 到 _agentMessages 末尾）→ 然后
  /// 按 index 切。partial 会和被回滚的消息一起被 `removeRange` 砍掉，行为干净。
  /// 返回 Future[bool] 是为了与新签名 await 链一致；运行中不再返回 false，
  /// 业务校验失败（越界/非 user）仍返回 false。
  Future<bool> rollbackToMessage(
    int index, {
    required void Function(String content) contentCallback,
  }) async {
    // 运行中：先 cancel 落 partial（partial 在末尾会被下方 removeRange 一并砍掉）
    await _interruptIfRunning();

    final uiMsgs = _uiMessages;
    if (index < 0 || index >= uiMsgs.length) {
      LoggerService.instance.w(
        'ScenarioSession [$scenarioId] 回滚索引越界: index=$index, len=${uiMsgs.length}',
        category: LogCategory.ai,
        tags: ['session', 'rollback', 'out_of_bounds', scenarioId],
      );
      return false;
    }
    final target = uiMsgs[index];
    if (target.role != AgentChatRole.user) {
      LoggerService.instance.w(
        'ScenarioSession [$scenarioId] 回滚目标非 user 消息',
        category: LogCategory.ai,
        tags: ['session', 'rollback', 'not_user', scenarioId],
      );
      return false;
    }

    // UI index → agent index：在 _agentMessages 中找到对应 uiMsgs[index] 的位置。
    // _uiMessages 包含 user 和 assistant 回合（system/tool 被跳过/吸收，
    // 且同一回合的连续 assistant 消息合并为一条 UI 消息），因此按投影分组计数：
    // assistant 只有在不处于「上一条可见消息也是 assistant」的合并运行中时
    // 才算新的 UI 条目。
    final agentIdx = _findAgentIndexForUiIndex(_agentMessages, index);
    if (agentIdx < 0) return false;

    final userContent = _agentMessages[agentIdx].content ?? '';
    LoggerService.instance.i(
      'ScenarioSession [$scenarioId] 回滚至 agentIdx=$agentIdx, '
      '删除之后 ${_agentMessages.length - agentIdx} 条 agent 消息',
      category: LogCategory.ai,
      tags: ['session', 'rollback', scenarioId],
    );

    _agentMessages.removeRange(agentIdx, _agentMessages.length);
    _state = _state.copyWith(
      messages: _uiMessages,
      isLoading: false,
      streamingSegments: const [],
      error: null,
    );
    _notifyStateChanged();

    unawaited(
        _persistence.rewriteAgentMessagesInDb(agentIdx, logTag: 'db_rewrite'));
    // rollback 砍掉了 user 消息及其后所有内容，失败轮标记必然失效 → 清空避免 retry 误用
    _failedRoundStartIndex = null;
    contentCallback(userContent);
    return true;
  }

  /// 统一中断守卫 — 所有写操作的第一道（也是唯一一道）运行中处理。
  ///
  /// 设计契约（interrupt-then-act）：运行中触发任何写操作 = 先 cancel 落库当前
  /// partial，再执行新操作。UI 层不再做业务拦截，只保留纯视觉反馈。
  /// 切场景（跨 scenarioId）不走此路径，保持 by design 的"不杀 Agent"。
  Future<void> _interruptIfRunning() async {
    if (!_isRunning) return;
    LoggerService.instance.i(
      'ScenarioSession [$scenarioId] 写操作触发中断运行中的 agent',
      category: LogCategory.ai,
      tags: ['session', 'interrupt', scenarioId],
    );
    await cancel();
  }
}
