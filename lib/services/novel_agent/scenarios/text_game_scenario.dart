/// 文字游戏场景
///
/// 一个游戏 = text_game 场景下的一个 chat_session（text_games.chatSessionId
/// 关联），消息链是剧情的真理源。上下文布局（缓存友好）：静态协议在
/// system prompt（[buildSystemPrompt]），设定数据每轮经 factory 重新加载后
/// 由 [buildDynamicContext] 渲染、拼在请求尾部（不落库，改卡/改设定后下一轮
/// 即生效，且不使 prompt cache 前缀失效）。
///
/// 统一模型：游戏必须绑定小说，**角色卡共享小说的 characters 表**——factory
/// 每次运行按参战名单加载角色卡（含玩家角色卡），GM 不再维护拷贝设定：
/// - 台词只能出自参战角色卡；剧情需要新角色时用本场景的 `create_character`
///   建卡（自动加入参战名单，落角色卡版本记录）
/// - `update_game_state` 把重大变化写进角色卡的 currentState（近况演化层，
///   source='text_game'，带原因 → 角色卡版本历史可溯源可回滚）
///
/// 核心体验（settings.coreExperience）：用户想获得的游玩感受（节奏/爽感来源/
/// 描写密度/人称/挫败感），创建时必问、用户可在设定编辑页改。动态块置顶
/// 渲染并在静态协议里声明为**最高准则**——本协议原有的通用节奏默认值
/// （300-600 字/回合）退为"未设定核心体验时"的兜底，否则用户的体验诉求
/// 会被写死的 house style 压过。
///
/// 回合协议（系统提示词中约束 + 工具校验兜底）：
/// - 旁白（环境/时间/动作/神态描写）→ `narrate(text)`；角色台词 →
///   `speak(character, text)`，text 只放直接引语（台词与描写分离，
///   玩家端两种段渲染样式不同）
/// - 回合必以 `present_choices(choices)` 收尾（2-4 项）；它是终止工具
///   （[terminalToolNames]），调用成功 AgentLoop 即结束本回合，不逼 GM 续写
/// - 剧情内容禁止裸文本输出；onNoToolCalls 注入一次协议提醒
///
/// 回合内容**一次性展示**：GM 写作期间玩家只看到进度（运行状态条 + GM
/// 幕后），本回合产出在回合收尾时才进入消息链进入剧情流——因此 GM 写错可
/// 用【后悔重置】（discard_output，loop 层拦截）撤回未展示的草稿重来。
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:novel_app/core/providers/database_providers.dart'
    show characterRepositoryProvider, textGameRepositoryProvider;
import 'package:novel_app/core/providers/text_game_providers.dart';
import 'package:novel_app/models/character.dart';
import 'package:novel_app/models/character_revision.dart'
    show CharacterRevisionSource;
import 'package:novel_app/models/novel.dart';
import 'package:novel_app/models/text_game.dart';
import 'package:novel_app/services/image_generation/image_generation_providers.dart';
import 'package:novel_app/services/logger_service.dart';

import '../agent_scenario.dart';
import 'text_game_prompt.dart';
import 'text_game_tools.dart';

part 'text_game_scenario_state.dart';
part 'text_game_scenario_context.dart';
part 'text_game_scenario_tools.dart';

/// 协议提醒标记：nudge 文本前缀。该文本会被 AgentLoop emit 成正文并落库，
/// 游玩页投影器按此前缀过滤，不把协议提醒渲染进剧情流。
const String kGameProtocolNudge = '【协议提醒】';

class TextGameScenario with AgentScenarioCleanupMixin implements AgentScenario {
  final Ref _ref;

  /// 概率判定的随机源（测试可注入固定序列）
  final Random _random;

  /// 当前游戏（factory 每次运行按 textGameId 重新加载，设定即时生效）
  final TextGame game;

  /// 绑定的小说（被删除时为 null，动态上下文优雅降级）
  final Novel? novel;

  /// 参战角色卡（characters 表行，含玩家角色卡；factory 按参战名单加载）
  final List<Character> cast;

  /// 玩家角色卡（未设置/名单缺卡时为 null）
  Character? get _playerCard {
    final id = game.settings.playerCharacterId;
    if (id == null) return null;
    for (final c in cast) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// 可发言的登场角色（参战名单去掉玩家角色——玩家由用户自己扮演）
  List<Character> get _npcCards =>
      cast.where((c) => c.id != game.settings.playerCharacterId).toList();

  TextGameScenario(
    this._ref,
    this.game, {
    required this.novel,
    required this.cast,
    Random? random,
  }) : _random = random ?? Random();

  @override
  String get id => ScenarioIds.textGame;

  @override
  String get displayName => '文字游戏';

  /// present_choices 是交付型终止工具：选项提交给玩家即回合结束。
  /// 不终止的话 AgentLoop 会继续请求下一轮，onNoToolCalls 的协议提醒会
  /// 逼着 GM 把剧情重演一遍（玩家端看到重复内容 + 第二组选项）。
  @override
  Set<String> get terminalToolNames => const {'present_choices'};

  /// 【后悔重置】可撤回的展示类工具：旁白/台词/选项。
  /// 回合内容等 AgentDone 才一次性展示，GM 发现自己写错时可用
  /// discard_output 撤回这些草稿重来——玩家从未看到过。状态类工具
  /// （update_game_state / roll_random_event / create_scene_image）已落库/
  /// 回填，不在可撤集合（撤叙述不撤账本会造成不一致）。
  @override
  Set<String> get retractableToolNames =>
      const {'narrate', 'speak', 'present_choices'};

  @override
  List<Map<String, dynamic>> get tools => [
        narrateToolDefinition,
        speakToolDefinition,
        presentChoicesToolDefinition,
        discardOutputToolDefinition,
        // manual 策略不注入生图工具（工具面硬约束，agent 无法主动调用）；
        // 玩家手动生成走游玩页输入指令。auto 时工具面含 create_scene_image。
        if (game.settings.rules.imagePolicy == GameImagePolicy.auto)
          createSceneImageToolDefinition,
        updateGameStateToolDefinition,
        createGameCharacterToolDefinition,
        rollRandomEventToolDefinition,
      ];

  /// 静态系统提示词：只放 GM 身份与输出协议（整个 run 周期内不变，
  /// 保持请求前缀稳定以命中供应商的 prompt cache）。
  ///
  /// 设定数据（世界观/角色档案/规则）在 [buildDynamicContext]——每轮重新
  /// 生成、拼在请求尾部，改卡或改设定后下一轮即生效，且不会使缓存前缀失效。
  /// 静态系统提示词：五节原则（输出纪律/回合节奏/玩家主权/配套工具/自纠错），
  /// 文本构建在 `text_game_prompt.dart`（协议演进只改那个文件）。
  @override
  String buildSystemPrompt(AgentScenarioContext context) =>
      buildTextGameSystemPrompt(game.title);

  /// 动态设定块：每轮从最新设定渲染，拼在请求尾部（最后一条 user 消息前缀）。
  /// 角色档案/近况来自共享角色卡（factory 运行时加载），改卡后下一轮生效。
  @override
  String buildDynamicContext(AgentScenarioContext context) =>
      _buildTextGameDynamicContext(
        game: game,
        novel: novel,
        npcCards: _npcCards,
        playerCard: _playerCard,
      );

  @override
  Future<String> executeTool(
    String name,
    Map<String, dynamic> args, {
    void Function(int generatedChars)? onProgress,
    String? toolCallId,
  }) =>
      _runToolExecution(name, args);

  /// 协议纠偏：本回合零工具调用时注入一次提醒（防重复标志控制，每次运行最多一次）
  bool _protocolNudged = false;

  @override
  Future<String?> onNoToolCalls(List<ChatMessage> messages) async {
    if (_protocolNudged) return null;
    _protocolNudged = true;
    return '$kGameProtocolNudge 本回合没有调用任何工具，直接输出的正文玩家看不到'
        '（剧情必须经工具渲染）。请把刚才的内容改用工具重新输出：旁白用 '
        'narrate，台词用 speak，并以 present_choices 结束回合。';
  }

  /// 文字游戏无经验记忆闭环（implements 语义下需显式给出实现）
  @override
  Future<List<String>> getMemories() async => const [];

  @override
  Future<MemoryPatchResult> patchMemory(int? index, String newText) async {
    return MemoryPatchResult.error('patch_memory 在文字游戏场景不可用', const []);
  }
}
