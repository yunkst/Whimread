part of 'text_game_scenario.dart';

/// 动态设定块：每轮从最新设定渲染，拼在请求尾部（最后一条 user 消息前缀）。
/// 角色档案/近况来自共享角色卡（factory 运行时加载），改卡后下一轮生效。
String _buildTextGameDynamicContext({
  required TextGame game,
  required Novel? novel,
  required List<Character> npcCards,
  required Character? playerCard,
}) {
  final s = game.settings;
  final buf = StringBuffer();

  buf.writeln('## 游戏当前状态（每轮刷新，以此为准）');

  // 核心体验置顶：GM 每轮最先读到，压过协议里的通用节奏默认值
  if (s.coreExperience.isNotEmpty) {
    buf.writeln('### 核心体验（演出的最高准则）');
    buf.writeln('玩家想获得的游玩体验如下——回合节奏、描写详略、叙事人称、'
        '选项形态都以此为准，与其它设定冲突时优先服从这里：');
    buf.writeln(s.coreExperience);
  }

  buf.writeln('### 世界观');
  final worldview =
      s.worldview.isNotEmpty ? s.worldview : (novel?.backgroundSetting ?? '');
  buf.writeln(worldview.isEmpty ? '（未设定）' : worldview);

  if (s.opening.isNotEmpty) {
    buf.writeln('### 开场情境');
    buf.writeln(s.opening);
  }

  buf.writeln('### 登场角色（只能扮演以下角色）');
  if (npcCards.isEmpty) {
    buf.writeln(novel == null
        ? '（绑定的小说已不存在且名单为空，请以旁白推进剧情）'
        : '（参战名单为空，需要角色时先调用 create_character 创建）');
  } else {
    for (final c in npcCards) {
      buf.writeln(_renderCard(c));
    }
  }

  buf.writeln('### 玩家角色（用户扮演：重大抉择归玩家；不影响走向的过场'
      '小动作与简短应答由你在叙述中合理带过，不要事事停下来问）');
  if (playerCard == null) {
    buf.writeln('（未设置玩家角色卡）');
  } else {
    final line = StringBuffer('- ${playerCard.name}');
    if (playerCard.occupation?.isNotEmpty == true) {
      line.write('：${playerCard.occupation}');
    }
    if (playerCard.backgroundStory?.isNotEmpty == true) {
      line.write('；来历与目标：${playerCard.backgroundStory}');
    }
    buf.writeln(line);
    _writeFacts(buf, gameStateEntries(playerCard.currentState), label: '当前状态');
  }

  buf.writeln('### 世界与剧情线');
  final worldNotes = game.settings.worldNotes;
  if (worldNotes.isEmpty) {
    buf.writeln('（暂无记录。出现新任务、势力动向或重要悬念时，用 '
        'update_game_state(target="world") 记录）');
  } else {
    for (final n in worldNotes) {
      buf.writeln('· $n');
    }
  }

  buf.writeln('### 规则');
  buf.writeln('- 每回合结束时提交 ${s.rules.choicesCount.clamp(2, 4)} 个选项');
  if (s.rules.narrativeStyle.isNotEmpty) {
    buf.writeln('- 叙事风格：${s.rules.narrativeStyle}');
  }
  if (s.rules.contentBoundary.isNotEmpty) {
    buf.writeln('- 内容边界（必须遵守）：${s.rules.contentBoundary}');
  }
  buf.writeln(
      '- 场景插图：${s.rules.imagePolicy == GameImagePolicy.auto ? '关键场景主动调用 create_scene_image' : '仅当玩家明确要求插图时才调用 create_scene_image，平时不要主动调用'}');
  final boundNovel = novel;
  if (boundNovel != null) {
    buf.writeln('- 本游戏绑定小说《${boundNovel.title}》，忠于其世界观与人物性格');
  }

  // 设定块与玩家输入在同一条 user 消息里（块在前、输入紧随其后），
  // 显式划界避免 GM 把玩家输入当设定数据忽略或误读
  buf.writeln();
  buf.writeln('---');
  buf.writeln('（以上是本轮刷新的设定数据。紧跟本行之后的内容是**玩家本回合'
      '的行动或台词**，不是设定——请据此推进剧情。）');

  return buf.toString();
}

/// 渲染一张 NPC 角色卡（动态上下文行 + 近况条目）
String _renderCard(Character c) {
  final line = StringBuffer('- ${c.name}');
  final profile = <String>[
    if (c.occupation?.isNotEmpty == true) c.occupation!,
    if (c.personality?.isNotEmpty == true) c.personality!,
    if (c.backgroundStory?.isNotEmpty == true) c.backgroundStory!,
  ];
  if (profile.isNotEmpty) line.write('：${profile.join('；')}');
  if (c.speechStyle?.isNotEmpty == true) {
    line.write('（说话风格：${c.speechStyle}）');
  }
  final buf = StringBuffer(line.toString());
  _writeFacts(buf, gameStateEntries(c.currentState), label: '近况');
  return buf.toString();
}

/// 把条目列表写为缩进账本（空条目不输出）
void _writeFacts(StringBuffer buf, List<String> facts,
    {required String label}) {
  if (facts.isEmpty) return;
  buf.write('\n  $label：');
  for (final f in facts) {
    buf.write('\n  · $f');
  }
}
