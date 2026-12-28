/// 场景会话 — 每个 scenarioId 对应一个独立运行时
///
/// v32 统一历史模型：
/// - 内部以 agent 视角的 `List<ChatMessage>`（_agentMessages）为真理源，
///   含完整 ReAct 链（system/user/assistant/tool）。
/// - DB 直接存 agent ChatMessage（chat_messages 表 v32），hydrate 时 1:1 还原。
/// - UI 通过 _projectUiMessages 把 agent messages 投影为 AgentChatMessage
///   （含 segments）；同一回合（相邻 user 之间）的连续 assistant 消息合并为
///   一条，与流式气泡结构对齐。
/// - 落库时机：user 消息即时落库；assistant 回合（含 tool 调用/结果）在
///   AgentDoneEvent/cancel 时从 _pendingSegments 重建并批量落库。
/// - 压缩 / retry / rollback 以内存为基准原子重写 DB（replaceMessages 单事务），保证内存与 DB 一致。
///
/// 隔离设计（保留）：
/// - 每个 scenarioId → 独立的 ScenarioSession
/// - 每个 ScenarioSession 有自己的 _pendingSegments、_agentSub、CancellationToken
/// - 切场景不杀 Agent，只是 UI 切到另一个 session 的视图
///
/// 拆分单元（同库 part，本文件保留会话状态与公开编排）：
/// - scenario_session_events.dart       事件订阅 / runId 隔离 / 事件分发 / finalize
/// - scenario_session_projection.dart   agent messages → UI 投影（纯函数）
/// - scenario_session_history.dart      hydrate / adoptSession / clear / rollback
/// - scenario_session_compaction.dart   上下文压缩处理
/// - scenario_session_rewrite.dart      标注重写启动与结果计算
/// - scenario_session_retry.dart        回合级 / 工具级重试
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show VoidCallback, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../utils/cancellation_token.dart';
import '../../models/agent_chat_message.dart';
import '../../models/chat_session.dart';
import '../../models/paragraph_annotation.dart';
import '../../repositories/chat_session_repository.dart';
import '../../services/logger_service.dart';
import '../../services/novel_agent/agent_event.dart';
import '../../services/novel_agent/compaction_note_parser.dart';
import '../../services/novel_agent/scenarios/writing_scenario.dart';
import '../../services/novel_agent/tool_retry_policy.dart';
import '../../services/novel_agent/tool_result_formatter.dart';
import '../../services/novel_agent/agent_scenario.dart';
import '../../services/novel_agent/agent_scenario_factory.dart';
import '../../services/novel_agent/novel_agent_service.dart';
import '../../services/dsl_engine/llm_provider.dart' show ChatMessage, ToolCall;
import 'chat_session_providers.dart';
import 'current_novel_provider.dart';
import 'database_providers.dart';
import 'agent_chat_state.dart';
import 'agent_session_persistence.dart';
import 'ask_user_providers.dart';
import 'reading_context_providers.dart';
import 'subagent_providers.dart';
import 'webview_providers.dart';

part 'scenario_session_events.dart';
part 'scenario_session_projection.dart';
part 'scenario_session_history.dart';
part 'scenario_session_compaction.dart';
part 'scenario_session_rewrite.dart';
part 'scenario_session_retry.dart';

/// 按标注重写章节的运行结果
///
/// 由 [ScenarioSession.startAnnotationRewrite] 在 agent 回合结束时计算并返回。
/// 调用方（阅读页）据此判断是否清理本章节的段落标注（已重写则清除，失败则保留以便重试）。
class AnnotationRewriteOutcome {
  /// 整体成功：LLM 至少有一次成功的 update_chapter_content 写库 + 没有致命错误。
  final bool success;

  /// 失败原因（仅 success=false 时非空）
  final String? error;

  /// 累计成功写库的 update_chapter_content 次数
  final int updateCount;

  const AnnotationRewriteOutcome({
    required this.success,
    this.error,
    this.updateCount = 0,
  });

  factory AnnotationRewriteOutcome.failure(String error) =>
      AnnotationRewriteOutcome(success: false, error: error);
}

/// 判定主 ScenarioSession 是否应处理某个 [AgentEvent]。
///
/// 主 Agent、子 Agent 与其它并发场景共享同一条广播流。只有 runId 与当前
/// 主会话的 activeRunId 精确匹配的事件才能进入消息链；裸事件（runId=null）
/// 一律忽略，避免历史兼容路径重新引入跨场景污染。
bool shouldMainSessionHandleEvent(AgentEvent event, String? activeRunId) {
  return activeRunId != null && event.runId == activeRunId;
}

/// 场景会话生命周期状态
enum SessionLifecycle {
  fresh,
  active,
  idle,
  disposed,
}

/// 场景会话 — 每个场景的独立运行时
class ScenarioSession
    with
        ScenarioSessionCompaction,
        ScenarioSessionHistory,
        ScenarioSessionMessageChain,
        ScenarioSessionAnnotationRewrite,
        ScenarioSessionRetry {
  @override
  final String scenarioId;
  @override
  final Ref _ref;

  /// 当前会话 id（可空：用户从未建过 session / 还没从 DB 选中）
  @override
  int? _sessionId;
  int? get sessionId => _sessionId;

  // ===== agent 视角历史（v32 真理源）=====
  /// 完整 ReAct 链：system(运行时注入不存)/user/assistant/tool。
  /// hydrate 时从 DB 1:1 还原；运行时由 agent 事件流增量更新。
  @override
  final List<ChatMessage> _agentMessages = [];

  /// visibleForTesting：暴露内部 agent 消息列表供测试断言。
  @visibleForTesting
  List<ChatMessage> get agentMessages => List.unmodifiable(_agentMessages);

  // ===== 运行时状态 =====
  @override
  bool _isRunning = false;
  @override
  bool _isTokenCancelled = false;
  @override
  CancellationToken? _runCancellationToken;
  @override
  final List<AgentChatSegment> _pendingSegments = [];
  @override
  StreamSubscription<AgentEvent>? _agentSub;

  /// 当前主 Agent run 的隔离 id。每轮递增，取消后立即清空；旧 run 的迟到
  /// 事件因 id 不匹配不会进入新回合。文字游戏游玩页也读取此值过滤 GM 事件。
  @override
  String? _activeRunId;
  @override
  int _runSequence = 0;
  String? get activeRunId => _activeRunId;

  /// 失败轮 partial 起点（_agentMessages 索引）：finalize error 时记录为「最后一条 user 索引 + 1」
  /// retryLastRound 据此砍除失败轮残留。AgentDoneEvent 时清空。
  @override
  int? _failedRoundStartIndex;

  // ===== 标注重写（仅 annotation_rewrite 场景使用） =====
  /// 本会话正在跑的标注重写目标（仅 annotation_rewrite 场景在改写运行时设置）。
  /// [_buildScenarioContext] 据此把 rewriteTarget 注入 AgentScenarioContext，
  /// factory 据此构造 AnnotationRewriteScenario 把工具锁死在目标章节上。
  AnnotationRewriteTarget? _pendingRewriteTarget;

  /// 标注重写结果的等待器（startAnnotationRewrite 在 run 启动时设置，
  /// 由 finalize / cancel 路径完成后填充 AnnotationRewriteOutcome 后置 null）。
  @override
  Completer<AnnotationRewriteOutcome>? _rewriteCompleter;

  /// 标注重写本轮的起始 agent 消息索引（含本轮 user）。finalize 后从该索引起扫描
  /// _agentMessages 计算成功 update 次数；用来排除历史轮次对本轮结果的干扰。
  @override
  int? _rewriteStartAgentIndex;

  // ===== 番外创作（主聊 writing 场景直接创作） =====
  /// 本会话已定位的番外写入目标（create_side_story 工具成功后由
  /// ToolCallEndEvent 接线设置，仿 _handleSelectNovelFromResult 模式）。
  /// [_buildScenarioContext] 据此把 sideStoryWritingTarget 注入 context，
  /// save_side_story_chapter 据此落库进番外命名空间。仅存内存——进程重启
  /// 后由 Agent 重调 create_side_story（锚点+需求幂等查库）找回，不丢不重。
  ActiveSideStoryWritingTarget? _activeSideStory;

  /// 记录番外写入目标（scenario_session_events 的工具事件接线入口。
  /// 同库 mixin 只能调 mixin 声明面内的成员——selectNovel 同款模式）
  @override
  void applySideStoryTarget(ActiveSideStoryWritingTarget target) {
    _activeSideStory = target;
  }

  // ===== 会话状态 =====
  @override
  late AgentChatState _state;
  SessionLifecycle _lifecycle = SessionLifecycle.fresh;

  /// DB 持久化协作类（从本类拆出，见 agent_session_persistence.dart）。
  /// 通过闭包直接读本类的活状态（sessionId / _currentNovel / _agentMessages），
  /// 不复制列表，保证重写 DB 时看到的与内存真理源一致。
  @override
  late final AgentSessionPersistence _persistence = AgentSessionPersistence(
    ref: _ref,
    scenarioId: scenarioId,
    sessionId: () => _sessionId,
    currentNovel: () => _currentNovel,
    agentMessages: () => _agentMessages,
  );

  // ===== 当前小说（按 Session 隔离）=====
  @override
  CurrentNovel? _currentNovel;

  // ===== 状态变更通知回调 =====
  VoidCallback? _onStateChanged;

  ScenarioSession({
    required this.scenarioId,
    required Ref ref,
    int? initialSessionId,
  })  : _ref = ref,
        _sessionId = initialSessionId {
    final info = AgentScenarioFactory.availableScenarios
        .where((s) => s.id == scenarioId)
        .firstOrNull;
    _state = AgentChatState(
      scenarioId: scenarioId,
      scenarioDisplayName: info?.displayName ?? scenarioId,
    );
  }

  /// UI 视图消息：从 _agentMessages 投影出 user/assistant（含 segments）。
  @override
  List<AgentChatMessage> get _uiMessages => _projectUiMessages(_agentMessages);

  /// 投影：agent ChatMessage 列表 → UI AgentChatMessage 列表
  /// （测试可达入口；纯函数实现见 scenario_session_projection.dart）
  @visibleForTesting
  static List<AgentChatMessage> projectUiMessagesForTest(
          List<ChatMessage> msgs) =>
      _projectUiMessages(msgs);

  AgentChatState get state => _state;
  bool get isRunning => _isRunning;
  SessionLifecycle get lifecycle => _lifecycle;
  CurrentNovel? get currentNovel => _currentNovel;

  void setOnStateChanged(VoidCallback? callback) {
    _onStateChanged = callback;
  }

  /// 发送消息 — Agent 在本 session 内独立运行
  ///
  /// A 方案：运行中不再 cancel 落 partial，改为把 user 消息落库 +
  /// 投到 service 的 inject 队列，让下一轮 LLM 调用看到（不打断当前轮）。
  /// 非运行中保持原逻辑（_beginAgentRun）。
  Future<void> sendMessage({
    required String content,
    List<String> imageMediaIds = const [],
  }) async {
    final text = content.trim();
    if (text.isEmpty && imageMediaIds.isEmpty) return;

    await _ensureSessionId();

    // 拼接 agent 视角 content：图片占位文本（图在前）+ 用户原文
    final buf = StringBuffer();
    for (final id in imageMediaIds) {
      buf.writeln('[用户上传了图片 mediaId=$id]');
    }
    if (text.isNotEmpty) {
      buf.write(text);
    }
    final agentContent = buf.toString().trim();

    LoggerService.instance.i(
      'ScenarioSession [$scenarioId] 发送消息: length=${agentContent.length} '
      'images=${imageMediaIds.length} sessionId=$_sessionId running=$_isRunning',
      category: LogCategory.ai,
      tags: ['session', 'send', scenarioId],
    );

    // user 消息即时进 _agentMessages + 落库（与现状一致；A 方案下这是
    // 即时落库 + 后续 inject 双轨写入，_agentMessages 不重复加）
    final userMsg = ChatMessage(role: 'user', content: agentContent);
    _agentMessages.add(userMsg);
    final isRunningNow = _isRunning;

    _state = _state.copyWith(
      messages: _uiMessages,
      isLoading: true,
      // 真正新一轮 sendMessage（非 inject）清零 supplementaryCount
      supplementaryCount: isRunningNow ? null : 0,
    );
    _notifyStateChanged();
    await _persistence.persistAgentMessage(userMsg);

    // 运行中：把 user 消息投到 service 队列，由 loop 下一轮 drain。
    // 不调 _beginAgentRun（已有 loop 在跑）。queue 立即返回 + emit 反馈事件，
    // 用户在 UI 上看到"已补充"的 supplementaryCount +1。
    //
    // 此处直接读 _isRunning（不缓存 persistAgentMessage 之前的快照），
    // 避免 AgentDoneEvent 在异步落库期间翻转标志导致的窄窗口竞态。
    if (_isRunning) {
      _ref.read(novelAgentServiceProvider).injectUserMessage(
            scenarioId,
            agentContent,
          );
      return;
    }

    await _beginAgentRun(agentContent);
  }

  /// ask_user 工具的 UI 作答入口
  ///
  /// 聊天卡片（AskUserCard）把用户点选/输入的结果投递给挂起的提问：
  /// 委托给 [askUserRegistryProvider] 完成对应 Completer，WritingScenario
  /// 的 ask_user 分支随即以答案 JSON 作为 tool result 返回，run 继续。
  /// 无匹配挂起项（已答过 / 已取消 / 会话重建后失效）返回 false。
  bool answerAskUser(
    String toolCallId, {
    List<String>? selected,
    String? freeText,
  }) {
    final ok = _ref.read(askUserRegistryProvider).answer(
          scenarioId: scenarioId,
          toolCallId: toolCallId,
          selected: selected,
          freeText: freeText,
        );
    LoggerService.instance.i(
      'ScenarioSession [$scenarioId] ask_user 作答 toolCallId=$toolCallId '
      'ok=$ok',
      category: LogCategory.ai,
      tags: ['session', 'ask_user', ok ? 'answered' : 'missed', scenarioId],
    );
    return ok;
  }

  /// 启动一轮 Agent 回合
  Future<void> _beginAgentRun(String userInput) async {
    _runCancellationToken = CancellationToken();
    _isTokenCancelled = false;
    _lifecycle = SessionLifecycle.active;
    _isRunning = true;
    _pendingSegments.clear();

    _state = _state.copyWith(
      isLoading: true,
      streamingSegments: const [],
      error: null,
    );
    _notifyStateChanged();

    try {
      await _runAgent(userInput);
    } catch (e, st) {
      LoggerService.instance.e(
        'ScenarioSession [$scenarioId] Agent 启动失败: $e',
        stackTrace: st.toString(),
        category: LogCategory.ai,
        tags: ['session', 'agent_run', 'failed', scenarioId],
      );
      _finalizeAgentResponse(error: 'Agent 启动失败: $e');
    }
  }

  /// 续跑 Agent —— 与 [_runAgent] 区别：不 append user、不调 sendMessage、走 resumeFromMessages。
  ///
  /// 调用前置条件：调用方已砍除失败轮残留，[_agentMessages] 末尾是 user（含）或 tool
  /// （之前 ReAct 失败在某 tool 调用之后）。无论哪种情况，service 都会原样传给 loop.run。
  @override
  Future<void> _resumeAgentRun() async {
    _runCancellationToken = CancellationToken();
    _lifecycle = SessionLifecycle.active;
    _isRunning = true;
    _isTokenCancelled = false;
    _pendingSegments.clear();

    _state = _state.copyWith(
      isLoading: true,
      streamingSegments: const [],
      error: null,
    );
    _notifyStateChanged();

    try {
      await _launchAgentRun(resume: true);
    } catch (e, st) {
      LoggerService.instance.e(
        'ScenarioSession [$scenarioId] 续跑 Agent 启动失败: $e',
        stackTrace: st.toString(),
        category: LogCategory.ai,
        tags: ['session', 'agent_run', 'resume_failed', scenarioId],
      );
      _finalizeAgentResponse(error: '续跑失败: $e');
    }
  }

  /// 取消本 session 的 Agent（不影响其他 session）
  ///
  /// 返回 Future 以便写操作 `await cancel()` 形成 interrupt-then-act 语义；
  /// 内部仍为同步逻辑（落库走 unawaited fire-and-forget），不引入真实异步等待。
  ///
  /// 任务 8：级联取消本 session 派出的所有活跃子 Agent（dispatch_subagent）。
  /// 主 Agent 中断时，子 Agent 也必须停下，否则它们的事件流仍在写
  /// `agentService.events`，虽然 [shouldMainSessionHandleEvent] 会过滤掉，
  /// 但子 Agent 自身仍在消耗 LLM/工具资源。parentSessionId 与
  /// [WritingScenario.executeTool] 写入侧保持一致，统一为 `sessionId.toString()`。
  @override
  Future<void> cancel() async {
    LoggerService.instance.i(
      'ScenarioSession [$scenarioId] 请求已取消',
      category: LogCategory.ai,
      tags: ['session', 'cancel', scenarioId],
    );

    // 先取消启动/运行期共享令牌，后续每个 await 边界都能立即观察到。
    _runCancellationToken?.cancel(reason: 'ScenarioSession.cancel');
    _isTokenCancelled = true;

    // 级联取消本 session 派出的所有活跃子 Agent run
    final sessionIdStr = _sessionId?.toString();
    if (sessionIdStr != null) {
      await _ref.read(subagentRunnerProvider).cancelAllForSession(sessionIdStr);
    }

    // 通过 service 层取消 agent_loop 正在检查的 token
    _ref.read(novelAgentServiceProvider).cancelFor(scenarioId);
    _activeRunId = null;
    _agentSub?.cancel();
    _agentSub = null;

    // 把 partial segments 落库为 assistant turn
    if (_pendingSegments.isNotEmpty) {
      _finalizeAgentResponse(partial: true);
    } else {
      _state = _state.copyWith(
        isLoading: false,
        streamingSegments: const [],
      );
      _isRunning = false;
      _lifecycle = SessionLifecycle.idle;
      _notifyStateChanged();
    }
    // 取消路径也要填充 rewrite completer（用户主动取消 → 视为失败，保留标注以便重试）
    _maybeCompleteRewriteCompleter(error: '已取消');
    _pendingRewriteTarget = null;
  }

  /// 切换当前小说（本 session 独享）
  @override
  Future<CurrentNovel?> selectNovel(int novelId) async {
    final novel = await selectCurrentNovel(_ref, novelId);
    if (novel != null) {
      _currentNovel = novel;
      _state = _state.copyWith(currentNovel: novel);
      _notifyStateChanged();
      // await 而非 fire-and-forget：返回时保证 DB（含自动命名）与内存一致，
      // 内部已 try/catch，持久化失败不影响本次选择结果。
      await _persistence.persistCurrentNovel();
    }
    return novel;
  }

  void dispose() {
    // 同步通知 agent loop 停止，避免 LLM/工具资源继续消耗；
    // cancelFor 内部用 _isTokenCancelled 做软中断，不会抛错。
    if (_isRunning) {
      try {
        _runCancellationToken?.cancel(reason: 'session disposed');
        _ref.read(novelAgentServiceProvider).cancelFor(scenarioId);
      } catch (e, st) {
        LoggerService.instance.e(
          'ScenarioSession [$scenarioId] dispose 时取消 Agent 失败: $e',
          stackTrace: st.toString(),
          category: LogCategory.ai,
          tags: ['session', 'dispose', 'cancel-error', scenarioId],
        );
      }
    }
    _agentSub?.cancel();
    _agentSub = null;
    _activeRunId = null;
    // 兜底：若有调用方正 await _rewriteCompleter.future，dispose 时必须完成，
    // 否则协程永久挂起。
    _maybeCompleteRewriteCompleter(error: 'session disposed');
    _pendingRewriteTarget = null;
    _lifecycle = SessionLifecycle.disposed;
  }

  // ===== 内部实现 =====

  @override
  void _notifyStateChanged() {
    _onStateChanged?.call();
  }

  @override
  void _notifyStateError(String error) {
    _state = _state.copyWith(error: error);
    _notifyStateChanged();
  }

  // ===== 持久化 =====
  //
  // DB 写入已拆分到 AgentSessionPersistence（agent_session_persistence.dart）：
  // - persistAgentMessage        ← 原 _persistAgentMessage（含索引定位修复）
  // - persistAgentMessages       ← 原 _persistAgentMessages
  // - persistCurrentNovel        ← 原 _persistCurrentNovel（含标题自动同步）
  // - rewriteAgentMessagesInDb   ← 原 _deleteAgentMessagesFromDb /
  //                                _deleteAgentMessagesBeforeDb（合并参数化）
  // - clearMessagesFromDb        ← 原 _clearMessagesFromDb

  /// 构造当前场景上下文
  ///
  /// text_game 场景特殊处理：
  /// - 按 chatSessionId 反查 text_games 注入 textGameId（factory 据此
  ///   加载游戏设定构造 TextGameScenario）
  /// - 不注入阅读上下文 / 当前小说（游戏的 user 消息是玩家输入，
  ///   阅读上下文前缀会污染玩家语义）
  @override
  Future<AgentScenarioContext> _buildScenarioContext(
      {CancellationToken? cancellationToken}) async {
    final isTextGame = scenarioId == ScenarioIds.textGame;
    final readingContext =
        isTextGame ? null : _ref.read(readingContextProvider);
    final webviewController =
        isTextGame ? null : _ref.read(webviewControllerProvider);
    final currentUrl = isTextGame ? null : _ref.read(webviewCurrentUrlProvider);

    final useHeadless = scenarioId == ScenarioIds.webviewExtract;

    int? textGameId;
    if (isTextGame && _sessionId != null) {
      try {
        final game = await _ref
            .read(textGameRepositoryProvider)
            .getByChatSessionId(_sessionId!);
        textGameId = game?.id;
      } catch (e, st) {
        LoggerService.instance.e(
          'ScenarioSession [$scenarioId] 反查文字游戏失败: sessionId=$_sessionId - $e',
          stackTrace: st.toString(),
          category: LogCategory.ai,
          tags: ['session', 'text_game', 'lookup', 'failed', scenarioId],
        );
      }
    }

    return AgentScenarioContext(
      readingContext: readingContext,
      webviewController: useHeadless ? null : webviewController,
      currentUrl: currentUrl,
      cancellationToken: cancellationToken ?? _runCancellationToken,
      useHeadlessWebView: useHeadless,
      currentNovelId: isTextGame ? null : _currentNovel?.id,
      currentNovelTitle: isTextGame ? null : _currentNovel?.title,
      rewriteTarget: _pendingRewriteTarget,
      sideStoryWritingTarget: _activeSideStory,
      textGameId: textGameId,
      chatSessionId: _sessionId,
    );
  }
}
