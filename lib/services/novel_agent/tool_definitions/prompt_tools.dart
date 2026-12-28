/// Agent 工具定义：写作技巧
library;

const listPromptTagsTool = {
  'type': 'function',
  'function': {
    'name': 'list_prompt_tags',
    'description': '获取写作技巧列表，支持按分类名筛选或获取全部。'
        '技巧按分类分组返回，每个技巧仅包含 id、名称和使用场景'
        '（不含提示词正文，以节省上下文）。\n'
        '查看某个技巧的完整提示词请用 get_prompt_tag。\n'
        '使用场景：\n'
        '- 用户想查看或了解可用的写作技巧\n'
        '- 需要为写作选择合适的技巧风格\n'
        '- 想了解某个分类下有哪些技巧',
    'parameters': {
      'type': 'object',
      'properties': {
        'categoryName': {
          'type': 'string',
          'description': '分类名称筛选（如"风格"、"场景"、"人物"、"情节"）。不填则返回全部分类及其技巧。',
        },
      },
      'required': <String>[],
    },
  },
};

const getPromptTagTool = {
  'type': 'function',
  'function': {
    'name': 'get_prompt_tag',
    'description': '查看指定技巧的完整提示词（promptText）。\n'
        '- 传入 id 精确查看单个技巧\n'
        '- 传入 name 按名称查看（大小写无关精确匹配；同名存在多个时一并返回）\n'
        '使用场景：\n'
        '- 已通过 list_prompt_tags 拿到技巧 id 或名称，想查看完整提示词\n'
        '- 引用或修改技巧前确认其提示词内容',
    'parameters': {
      'type': 'object',
      'properties': {
        'id': {
          'type': 'integer',
          'description': '技巧 ID（从 list_prompt_tags 获取）',
        },
        'name': {
          'type': 'string',
          'description': '技巧名称（大小写无关精确匹配）',
        },
      },
      'required': <String>[],
    },
  },
};

const savePromptTagTool = {
  'type': 'function',
  'function': {
    'name': 'save_prompt_tag',
    'description': '创建新技巧或更新已有技巧。\n'
        '- 传入 id 表示更新已有技巧（仅更新传入的字段）\n'
        '- 不传 id 表示创建新技巧（自动获取排序序号）\n'
        '- 通过分类名指定所属分类（如"风格"、"场景"、"人物"、"情节"）\n'
        '使用场景：\n'
        '- 用户想创建新的写作技巧\n'
        '- 用户想修改已有技巧的提示词或使用场景描述',
    'parameters': {
      'type': 'object',
      'properties': {
        'id': {
          'type': 'integer',
          'description': '已有技巧的 ID（从 list_prompt_tags 获取）。不传则创建新技巧。',
        },
        'categoryName': {
          'type': 'string',
          'description': '所属分类名称（如"风格"、"场景"、"人物"、"情节"）',
        },
        'name': {
          'type': 'string',
          'description': '技巧名称',
        },
        'reason': {
          'type': 'string',
          'description': '使用场景描述（简短一句话，说明何时该用这个技巧）',
        },
        'promptText': {
          'type': 'string',
          'description': '技巧的完整提示词文本',
        },
      },
      'required': ['categoryName', 'name', 'promptText'],
    },
  },
};

const deletePromptTagTool = {
  'type': 'function',
  'function': {
    'name': 'delete_prompt_tag',
    'description': '删除指定的写作技巧。\n'
        '使用场景：\n'
        '- 用户想删除不再需要的写作技巧\n'
        '- 用户想清理重复或错误的技巧',
    'parameters': {
      'type': 'object',
      'properties': {
        'id': {
          'type': 'integer',
          'description': '要删除的技巧 ID（从 list_prompt_tags 获取）',
        },
      },
      'required': ['id'],
    },
  },
};
