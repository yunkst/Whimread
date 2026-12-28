/// Agent 工具定义：文字游戏（创建 / 管理）
library;

const createTextGameTool = {
  'type': 'function',
  'function': {
    'name': 'create_text_game',
    'description': '根据与用户确认好的设定创建一个文字游戏（互动小说）。'
        '文字游戏必须绑定一本小说以共享角色卡：source_novel_id 传绑定小说的 id'
        '（list_novels 查），或先用 create_novel 建轻量小说壳。'
        '调用前提：① 已通读绑定小说的背景设定与大纲（get_background_setting '
        '/ get_outline，必要时抽读关键章节），对世界观、剧情脉络与人物关系'
        '有充分理解；② 该小说的主要人物与玩家角色已有完整角色卡（缺的先 '
        'create_character 创建，信息尽量填全）。参战角色**按角色名引用**，'
        '你无需关心其内部 id。调用前核心体验、世界观、玩家角色、规则已与'
        '用户逐项探讨并复述确认。创建成功后聊天窗口会出现「进入文字游戏」'
        '跳转按钮，提示用户点击即可直接开始游玩（游戏也会出现在底部'
        '「文字游戏」页）。',
    'parameters': <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'title': {
          'type': 'string',
          'description': '游戏标题（10 字以内，有辨识度）',
        },
        'source_novel_id': {
          'type': 'integer',
          'description': '绑定的小说 id（list_novels 返回的 id，必填）。参战角色卡都'
              '属于这本小说；自定义玩法就先用 create_novel 建一本轻量小说壳',
        },
        'coreExperience': {
          'type': 'string',
          'description': '核心体验（50-150 字，必填）：用户想在这个游戏里获得什么样的'
              '感受——**先问清用户再写**，不要替他臆测。覆盖维度：节奏'
              '（快节奏爽点密集 / 慢热沉浸铺陈）、爽感来源（碾压变强 / '
              '烧脑解谜 / 情感羁绊 / 恐怖求生）、描写密度、叙事人称'
              '（第二人称"你" / 第三人称）、失败与挫败（允许挫折 / '
              '一路顺风）。写成一段对 GM 的正向演出指令：GM 以它为最高'
              '准则，与其它设定冲突时优先服从它',
        },
        'opening': {
          'type': 'string',
          'description': '开场情境（50-150 字）：玩家开局所处的场景与处境',
        },
        'player_character_name': {
          'type': 'string',
          'description': '玩家角色名（绑定小说下已有完整角色卡的角色名；其「当前状态」'
              '会在游玩中随剧情演化）',
        },
        'character_names': {
          'type': 'array',
          'description': '参战角色名列表（可选）。缺省 = 绑定小说全部角色卡入列；仅当'
              '该小说角色很多、想聚焦主要角色时才传（2-6 个为宜，不含玩家'
              '角色），名字须为该小说下已存在的角色卡名',
          'items': {'type': 'string'},
        },
        'worldview': {
          'type': 'string',
          'description': '游戏世界观（100-300 字）。改编已有小说时省略=直接用该小说的'
              '背景设定；仅当需要偏离原作时才填',
        },
        'narrativeStyle': {
          'type': 'string',
          'description': '叙事风格/基调（如：悬疑压抑、轻快幽默、古龙式短句）',
        },
        'contentBoundary': {
          'type': 'string',
          'description': '内容边界（用户在意的尺度/禁忌；无特殊要求可省略）',
        },
        'choicesCount': {
          'type': 'integer',
          'description': '每回合选项数量（2-4，默认 3）',
        },
        'imagePolicy': {
          'type': 'string',
          'enum': ['auto', 'manual'],
          'description': '场景插图策略：auto=关键场景自动配图（默认）；'
              'manual=仅玩家手动要求时生成',
        },
      },
      'required': [
        'title',
        'source_novel_id',
        'coreExperience',
        'opening',
        'player_character_name'
      ],
    },
  },
};

const listTextGamesTool = {
  'type': 'function',
  'function': {
    'name': 'list_text_games',
    'description': '列出已创建的文字游戏（标题/来源/状态/最后游玩时间），'
        '供创建前查重或用户询问时使用。',
    'parameters': <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{},
    },
  },
};

const updateTextGameTool = {
  'type': 'function',
  'function': {
    'name': 'update_text_game',
    'description': '修改已创建文字游戏的设定（用户反悔改设定时使用；'
        '仅允许修改尚未游玩或用户明确要求修改的游戏）。'
        '只传需要修改的字段，未传字段保持不变。',
    'parameters': <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'game_id': {
          'type': 'integer',
          'description': 'list_text_games 返回的游戏 id',
        },
        'title': {'type': 'string', 'description': '新标题'},
        'coreExperience': {
          'type': 'string',
          'description': '新核心体验（用户想获得的游玩感受，GM 演出的最高准则）；'
              '传空串 = 清空，GM 回退通用演出节奏',
        },
        'worldview': {'type': 'string', 'description': '新世界观背景'},
        'opening': {'type': 'string', 'description': '新开场情境'},
        'narrativeStyle': {'type': 'string', 'description': '新叙事风格'},
        'contentBoundary': {'type': 'string', 'description': '新内容边界'},
        'choicesCount': {'type': 'integer', 'description': '新选项数量（2-4）'},
        'imagePolicy': {
          'type': 'string',
          'enum': ['auto', 'manual'],
          'description': '新插图策略',
        },
        'character_names': {
          'type': 'array',
          'description': '整体替换参战角色名列表（绑定小说下已存在的角色卡名；'
              '与 add/remove_character_names 互斥）',
          'items': {'type': 'string'},
        },
        'add_character_names': {
          'type': 'array',
          'description': '向参战名单追加角色名（增量，与 character_names 互斥）',
          'items': {'type': 'string'},
        },
        'remove_character_names': {
          'type': 'array',
          'description': '从参战名单移除角色名（玩家角色不可移除；'
              '与 character_names 互斥）',
          'items': {'type': 'string'},
        },
        'player_character_name': {
          'type': 'string',
          'description': '替换玩家角色名（绑定小说下已存在的角色卡名）',
        },
      },
      'required': ['game_id'],
    },
  },
};
