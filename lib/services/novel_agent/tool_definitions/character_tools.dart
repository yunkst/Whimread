/// Agent 工具定义：角色
library;

const listCharactersTool = {
  'type': 'function',
  'function': {
    'name': 'list_characters',
    'description': '获取当前小说的所有角色信息列表，包括名称、描述等。',
    'parameters': {
      'type': 'object',
      'properties': <String, dynamic>{},
      'required': <String>[],
    },
  },
};

const updateCharacterTool = {
  'type': 'function',
  'function': {
    'name': 'update_character',
    'description': '更新当前小说中已有角色的信息。只更新传入的字段，未传入的字段保持不变。'
        'name 来自 list_characters 返回的角色名。',
    'parameters': {
      'type': 'object',
      'properties': {
        'name': {
          'type': 'string',
          'description': '要更新的角色名称（来自 list_characters）',
        },
        'gender': {
          'type': 'string',
          'description': '性别（如 "男" / "女" / "未知"）',
        },
        'age': {
          'type': 'integer',
          'description': '年龄',
        },
        'occupation': {
          'type': 'string',
          'description': '职业',
        },
        'personality': {
          'type': 'string',
          'description': '性格特点',
        },
        'appearanceFeatures': {
          'type': 'string',
          'description': '外貌特征',
        },
        'bodyType': {
          'type': 'string',
          'description': '身材体型',
        },
        'clothingStyle': {
          'type': 'string',
          'description': '穿衣风格',
        },
        'backgroundStory': {
          'type': 'string',
          'description': '背景经历',
        },
        'aliases': {
          'type': 'array',
          'items': {'type': 'string'},
          'description': '别名列表（如 ["小李", "云哥"]）',
        },
        'avatarMediaId': {
          'type': 'string',
          'description': '头像媒体资源ID（图像），必须是 create_images 返回的 '
              'mediaId。写入前会校验存在性：无效 id 会被拒绝'
              '（media_not_found），此时先为角色生成肖像再重试，'
              '或省略该参数保持原头像不变。',
        },
        'reason': {
          'type': 'string',
          'description': '本次修改的一句话原因（如「根据第3章剧情补充背景」）。'
              '会记录到角色卡版本历史中，留空则不记录原因。',
        },
      },
      'required': ['name'],
    },
  },
};

const createCharacterTool = {
  'type': 'function',
  'function': {
    'name': 'create_character',
    'description': '在当前小说中创建一个新角色。name 必填，建议同时填齐外貌、性格、背景等结构化字段，'
        '以便后续写作时作为上下文注入。',
    'parameters': {
      'type': 'object',
      'properties': {
        'name': {
          'type': 'string',
          'description': '角色名称',
        },
        'gender': {
          'type': 'string',
          'description': '性别（如 "男" / "女" / "未知"）',
        },
        'age': {
          'type': 'integer',
          'description': '年龄',
        },
        'occupation': {
          'type': 'string',
          'description': '职业',
        },
        'personality': {
          'type': 'string',
          'description': '性格特点',
        },
        'appearanceFeatures': {
          'type': 'string',
          'description': '外貌特征',
        },
        'bodyType': {
          'type': 'string',
          'description': '身材体型',
        },
        'clothingStyle': {
          'type': 'string',
          'description': '穿衣风格',
        },
        'backgroundStory': {
          'type': 'string',
          'description': '背景经历',
        },
        'aliases': {
          'type': 'array',
          'items': {'type': 'string'},
          'description': '别名列表（如 ["小李", "云哥"]）',
        },
        'reason': {
          'type': 'string',
          'description': '创建该角色的一句话原因（如「剧情第3章新登场的铁匠」）。'
              '会记录到角色卡版本历史中。',
        },
      },
      'required': ['name'],
    },
  },
};

const deleteCharacterTool = {
  'type': 'function',
  'function': {
    'name': 'delete_character',
    'description': '删除当前小说中指定名字的角色。\n'
        'name 来自 list_characters 返回的角色名。删除后该角色不再出现在角色列表，'
        '也不会再作为写作上下文注入。\n'
        '⚠️ 破坏性操作：会从 characters 表删除该角色记录，无法恢复。'
        '删除前请先与用户确认意图，建议先用 list_characters 告知用户要删谁。\n'
        '使用场景：\n'
        '- 用户想删除多余/重复的角色\n'
        '- 角色已废弃不再需要\n'
        '注意：若该角色出现在已写好的章节正文中，正文字样不会被修改——删除只影响角色卡片数据。'
        '如需改正文请用 update_chapter_content / rewrite_chapter。',
    'parameters': {
      'type': 'object',
      'properties': {
        'name': {
          'type': 'string',
          'description': '要删除的角色名称（来自 list_characters）',
        },
      },
      'required': ['name'],
    },
  },
};
