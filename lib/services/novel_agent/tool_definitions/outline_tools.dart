/// Agent 工具定义：背景设定与大纲
library;

const getBackgroundSettingTool = {
  'type': 'function',
  'function': {
    'name': 'get_background_setting',
    'description': '获取当前小说的世界观与背景设定全文。'
        '修改背景设定（update_background_setting）前应先调用本工具了解当前内容，'
        '避免覆盖已有设定。当前小说未设置过背景设定时返回 empty=true 并引导创建。',
    'parameters': {
      'type': 'object',
      'properties': <String, dynamic>{},
      'required': <String>[],
    },
  },
};

const updateBackgroundSettingTool = {
  'type': 'function',
  'function': {
    'name': 'update_background_setting',
    'description': '更新当前小说的世界观和背景设定。会替换原有设定，请包含完整内容。',
    'parameters': {
      'type': 'object',
      'properties': {
        'setting': {
          'type': 'string',
          'description': '新的背景设定全文',
        },
      },
      'required': ['setting'],
    },
  },
};

const updateOutlineTool = {
  'type': 'function',
  'function': {
    'name': 'update_outline',
    'description': '对当前小说的大纲做精确字符串替换（局部修改）。\n'
        '参数说明：\n'
        '- oldString：要被替换的原文（建议先 get_outline 拿到当前 content，逐字复制其中片段，避免用臆测内容匹配失败）。\n'
        '- newString：替换后的内容（必须与 oldString 不同）。\n'
        '- replaceAll：可选，默认 false。true 表示替换所有匹配；false 时若 oldString 在大纲中出现多次会报 ambiguous_match。\n'
        '失败情况：\n'
        '- oldString 找不到 → not_found。请用 get_outline 返回的原文，逐字复制（含缩进）。\n'
        '- oldString 多处且未设 replaceAll=true → ambiguous_match。请补更多上下文行让匹配唯一，或设 replaceAll=true。\n'
        '- 大纲不存在 → not_found，请改用 write_outline 创建。\n'
        '- 想整篇重写或新建大纲，请改用 write_outline。',
    'parameters': {
      'type': 'object',
      'properties': {
        'oldString': {
          'type': 'string',
          'description': '要被替换的原文片段',
        },
        'newString': {
          'type': 'string',
          'description': '替换后的内容（必须与 oldString 不同）',
        },
        'replaceAll': {
          'type': 'boolean',
          'description': '是否替换所有匹配（默认 false）。',
        },
      },
      'required': ['oldString', 'newString'],
    },
  },
};

const writeOutlineTool = {
  'type': 'function',
  'function': {
    'name': 'write_outline',
    'description': '创建或整篇覆盖当前小说的大纲。会替换原有内容，请传入完整大纲。'
        '大纲不需要标题，内部用当前小说书名兜底。\n'
        '使用场景：\n'
        '- 首次创建大纲\n'
        '- 需要大范围重写（改动较多时比逐段 update_outline 更高效）\n'
        '- 现有大纲结构需要推翻重做\n'
        '只想改其中一小段请用 update_outline。',
    'parameters': {
      'type': 'object',
      'properties': {
        'content': {
          'type': 'string',
          'description': '大纲内容（Markdown格式）',
        },
      },
      'required': ['content'],
    },
  },
};

const getOutlineTool = {
  'type': 'function',
  'function': {
    'name': 'get_outline',
    'description': '获取当前小说的大纲内容。如果存在多个大纲，返回最新的一个。',
    'parameters': {
      'type': 'object',
      'properties': <String, dynamic>{},
      'required': <String>[],
    },
  },
};
