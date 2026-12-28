/// 文字游戏游玩页 — 全新独立页面（非聊天 Dialog、不搭聊天壳）
///
/// 结构：
/// - AppBar：游戏标题 + 查看设定 + 菜单（AI 配置 / 删除游戏）
/// - 剧情流 ListView：定稿投影（transcript）。**回合内容一次性展示**——
///   运行中不出现半成品内容（GM 可用【后悔重置】撤回重写），收尾时整段
///   进入列表并自动滚到底部
/// - 选项组随剧情流内联：回合结束的定稿组紧跟在剧情之后，可点可回溯，
///   不常驻输入区上方（常驻会长期压掉阅读空间）
/// - 底部：运行状态条（推进中/停止）→ 自由输入
/// - 新游戏扉页：标题 + 开场卡（开场情境/世界观，超一屏可滚动）+
///   固定「开始游戏」按钮
///
/// 离开页面不中断 agent（会话全局存活，回来重放）。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_motion.dart';

import '../../core/providers/text_game_providers.dart';
import '../../models/text_game.dart';
import '../../widgets/agent_chat/model_picker_sheet.dart';
import '../../widgets/text_game/game_intro_view.dart';
import '../../widgets/text_game/game_delete_confirm.dart';
import '../../widgets/text_game/game_play_dialogs.dart';
import '../../widgets/text_game/game_play_widgets.dart';
import '../../widgets/text_game/game_settings_sheet.dart';
import '../../widgets/text_game/game_transcript_list.dart';
import 'game_transcript_projector.dart';
import 'text_game_play_controller.dart';

class TextGamePlayScreen extends ConsumerStatefulWidget {
  final int gameId;

  const TextGamePlayScreen({super.key, required this.gameId});

  @override
  ConsumerState<TextGamePlayScreen> createState() => _TextGamePlayScreenState();
}

class _TextGamePlayScreenState extends ConsumerState<TextGamePlayScreen> {
  final _scrollController = ScrollController();
  final _inputController = TextEditingController();
  final _focusNode = FocusNode();

  int _lastItemCount = 0;

  /// 上一帧键盘高度（弹出时剧情流继续贴底）
  double _lastViewInset = 0;

  /// 已播过揭晓动画的判定 toolCallId：ListView 滚动重建/历史回放时
  /// 据此直接静态展示，揭晓扫动只在结果首展时播一次
  final Set<String> _settledRollIds = {};

  /// 已播过入场动画的选项组 toolCallId（同上，只播一次记账）
  final Set<String> _settledChoiceIds = {};

  /// 首次见到非空定稿链时的长度：此前的内容都是历史（含页面重入回放），
  /// 之后新增的玩家输入才播入场动画。-1 = 未播种
  int _seededTranscriptLen = -1;

  /// 剧情流条目总数：定稿链 + 可选 GM 幕后视图 + 末尾留白
  int _entryCount(TextGamePlayState state, bool showGmThinking) =>
      state.transcript.length +
      (_showGmView(state, showGmThinking) ? 1 : 0) +
      1;

  bool _showGmView(TextGamePlayState state, bool showGmThinking) =>
      showGmThinking && (state.gmThinking.isNotEmpty || state.gmAction != null);

  /// 历史播种：页面进入时定稿链里已有的内容一律视为已播过，
  /// 保证动画只为"本次到访期间新出现的内容"播放，历史永不重播
  void _seedAnimationBookkeeping(List<GameSegment> transcript) {
    // 回溯重选使定稿链缩短 → 以当前长度重新起算
    if (_seededTranscriptLen >= 0) {
      if (transcript.length < _seededTranscriptLen) {
        _seededTranscriptLen = transcript.length;
      }
      return;
    }
    if (transcript.isEmpty) return; // 新游戏空链，等内容出现再播种
    _seededTranscriptLen = transcript.length;
    for (final seg in transcript) {
      switch (seg) {
        case GameDiceRoll():
          _settledRollIds.add(seg.toolCallId);
        case GameChoices():
          final id = seg.toolCallId;
          if (id != null) _settledChoiceIds.add(id);
        default:
          break;
      }
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _inputController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  /// 跟随底部：条目数增长（新剧情/新选项/回合一次性展开）时触发。
  /// 回合内容收尾时整段进入 transcript（itemCount 一次跳变），一次
  /// 跟随即把整回合送到视野内；GM 思维链增长不驱动（避免频繁小抖动）。
  void _maybeScrollToBottom(int itemCount) {
    if (itemCount == _lastItemCount) return;
    final grew = itemCount > _lastItemCount;
    _lastItemCount = itemCount;
    if (!grew) return;
    _followBottom();
  }

  /// 若处于跟随状态（距底部较近）则滚到底（等一帧布局稳定后执行）。
  /// 用户回看历史（离底部较远）时不打断。
  void _followBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final position = _scrollController.position;
      // 跟随状态下距底部始终很小
      if (position.maxScrollExtent - position.pixels > 480) return;
      _scrollController.animateTo(
        position.maxScrollExtent,
        duration: AppMotion.base + AppMotion.fast,
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final provider = textGamePlayControllerProvider(widget.gameId);
    final state = ref.watch(provider);
    final controller = ref.read(provider.notifier);

    // 状态副作用统一走 listen（不在 build 里改字段/触发滚动——那依赖
    // "build 必被调用"的时序假设，build 重排后行为脆弱）：定稿链变化
    // → 动画记账 + 跟随滚动。provider 是 autoDispose，进页必经
    // initializing→loaded 转换，listen 必然收到非空链首帧。
    ref.listen(provider, (prev, next) {
      _seedAnimationBookkeeping(next.transcript);
      _maybeScrollToBottom(
          _entryCount(next, ref.read(gmThinkingVisibleProvider)));
    });

    if (state.initializing) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final game = state.game;
    if (game == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(state.error ?? '游戏不存在')),
      );
    }

    // 剧情条目：仅定稿投影。回合内容在收尾（AgentDone）时一次性进入
    // transcript——运行期间这里没有半成品内容，进度感由 GM 幕后 +
    // 底部「剧情推进中」状态条承担。条目在 itemBuilder 内按索引懒构建
    // （此前预构建全量 Widget 列表再喂 ListView.builder，长局重放时
    // 每次 rebuild 都 O(n) 构造，懒加载被彻底打破）。
    final showGmThinking = ref.watch(gmThinkingVisibleProvider);
    final entryCount = _entryCount(state, showGmThinking);

    // 键盘弹出：Scaffold 收缩可视区，剧情流末条会被顶出屏幕。
    // 跟随状态下继续贴底（与内容增长同一路径），回看历史时不打断
    final viewInset = MediaQuery.of(context).viewInsets.bottom;
    if (viewInset > _lastViewInset) _followBottom();
    _lastViewInset = viewInset;

    return Scaffold(
      appBar: AppBar(
        title: Text(game.title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: showGmThinking ? '隐藏 GM 思考' : '显示 GM 思考',
            icon: Icon(
              showGmThinking ? Icons.psychology : Icons.psychology_outlined,
            ),
            onPressed: () =>
                ref.read(gmThinkingVisibleProvider.notifier).toggle(),
          ),
          IconButton(
            tooltip: '查看设定',
            icon: const Icon(Icons.menu_book_outlined),
            onPressed: () => _showSettingsSheet(context, game),
          ),
          GamePlayOverflowMenu(
            isEmptyGame: state.isEmptyGame,
            onShowModelPicker: () => showAgentModelPickerSheet(context),
            onRestart: () => _confirmRestart(context, game),
            onDelete: () =>
                confirmDeleteGame(context, ref, game, popAfter: true),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: state.isEmptyGame
                  ? _buildEmptyGame(context, state, controller)
                  : GameTranscriptList(
                      transcript: state.transcript,
                      gmThinking: state.gmThinking,
                      gmAction: state.gmAction,
                      showGmView: _showGmView(state, showGmThinking),
                      entryCount: entryCount,
                      scrollController: _scrollController,
                      settledRollIds: _settledRollIds,
                      settledChoiceIds: _settledChoiceIds,
                      seededTranscriptLen: _seededTranscriptLen,
                      onChoiceSelected: (c) {
                        _focusNode.unfocus();
                        ref
                            .read(textGamePlayControllerProvider(widget.gameId)
                                .notifier)
                            .sendChoice(c);
                      },
                      onRollback: (seg) => _confirmRollback(context, seg),
                      onRollAnimated: (id) => _settledRollIds.add(id),
                      onChoiceAnimated: (id) => _settledChoiceIds.add(id),
                    ),
            ),
            // 回合级错误横幅：此前只在 game == null 时展示错误，回合失败
            // （首回合失败时 transcript 仍为空）用户完全看不到失败原因
            if (state.error != null) GamePlayErrorBanner(error: state.error!),
            if (state.agentRunning)
              GamePlayRunningStrip(onCancel: controller.cancelTurn),
            GamePlayComposer(
              inputController: _inputController,
              focusNode: _focusNode,
              manualImage:
                  game.settings.rules.imagePolicy == GameImagePolicy.manual,
              agentRunning: state.agentRunning,
              onSend: controller.sendInput,
            ),
          ],
        ),
      ),
    );
  }

  /// 新游戏扉页（GameIntroView）：开场情境/世界观可滚动，开始按钮固定底部
  Widget _buildEmptyGame(
    BuildContext context,
    TextGamePlayState state,
    TextGamePlayController controller,
  ) {
    final game = state.game;
    return GameIntroView(
      title: game?.title ?? '',
      opening: game?.settings.opening ?? '',
      worldview: game?.settings.worldview ?? '',
      onStart: controller.startGame,
    );
  }

  void _showSettingsSheet(BuildContext context, TextGame game) {
    showGameSettingsSheet(context, ref, game);
  }

  /// 回溯确认：删除该选择点之后的剧情，回到此处重新决定。
  /// 设定演化（角色近况/玩家状态）不随剧情回退。
  Future<void> _confirmRollback(BuildContext context, GameChoices seg) async {
    final confirmed = await showGameRollbackConfirmDialog(context);
    if (confirmed != true || !context.mounted) return;

    final ok = await ref
        .read(textGamePlayControllerProvider(widget.gameId).notifier)
        .rollbackToChoices(seg);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('回溯失败，请重试')),
      );
    }
  }

  /// 重新开始：确认后清空本局剧情回到扉页，设定保留。
  /// 动画记账一并复位——新一局的内容按"新到访"重新播入场/揭晓动画。
  Future<void> _confirmRestart(BuildContext context, TextGame game) async {
    final confirmed = await showGameRestartConfirmDialog(context, game);
    if (confirmed != true || !context.mounted) return;

    // 记账复位在前：清空后链长为 0 会先走"缩短重算"分支，把播种长度钉在
    // 0 上，新一局的内容反而不会按新到访重播
    setState(() {
      _settledRollIds.clear();
      _settledChoiceIds.clear();
      _seededTranscriptLen = -1;
      _lastItemCount = 0;
    });
    await ref
        .read(textGamePlayControllerProvider(widget.gameId).notifier)
        .restartGame();
  }
}
