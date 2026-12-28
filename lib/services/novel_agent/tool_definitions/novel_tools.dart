/// Agent 工具定义：小说导航与小说封面
library;

const listNovelsTool = {
  'type': 'function',
  'function': {
    'name': 'list_novels',
    'description': '列出书架中的所有小说，包括id、标题、作者和简介。'
        'id 是 select_novel 的必填参数。每次新会话开始时建议先调用本工具。',
    'parameters': {
      'type': 'object',
      'properties': <String, dynamic>{},
      'required': <String>[],
    },
  },
};

const selectNovelTool = {
  'type': 'function',
  'function': {
    'name': 'select_novel',
    'description': '切换当前工作小说。切换成功后，所有不传 novelId 的工具将作用于该小说，'
        'UI 窗口也会更新展示。\n'
        '使用场景：\n'
        '- 首次对话时选择目标小说\n'
        '- 用户要求"切换到另一本"时\n'
        '- 操作多本小说时切换上下文\n'
        'novelId 来自 list_novels 返回的 id 字段。',
    'parameters': {
      'type': 'object',
      'properties': {
        'novelId': {
          'type': 'integer',
          'description': '目标小说 ID（从 list_novels 获取）',
        },
      },
      'required': ['novelId'],
    },
  },
};

const createNovelTool = {
  'type': 'function',
  'function': {
    'name': 'create_novel',
    'description': '创建一本新的原创小说并自动切换为当前工作小说。'
        '创建成功后无需再调用 select_novel。\n'
        '使用场景：\n'
        '- 用户要求"新建一本小说"\n'
        '- 用户想从头开始写一本原创小说\n'
        '- 用户需要一本空白小说来组织章节内容',
    'parameters': {
      'type': 'object',
      'properties': {
        'title': {
          'type': 'string',
          'description': '小说标题',
        },
        'description': {
          'type': 'string',
          'description': '小说简介（可选）',
        },
      },
      'required': ['title'],
    },
  },
};

const setNovelCoverTool = {
  'type': 'function',
  'function': {
    'name': 'set_novel_cover',
    'description': '设置当前小说的封面。先用 create_images 生成图片拿到 mediaId，'
        '再把 mediaId 传到这里。封面展示时保持原比例裁剪（不拉伸变形），'
        '不会叠加书名文字。如需清空封面回到默认占位图，mediaId 传 null。',
    'parameters': {
      'type': 'object',
      'properties': {
        'mediaId': {
          'type': ['string', 'null'],
          'description': '由 create_images 返回的 mediaId；'
              '传 null 表示清空封面',
        },
      },
      'required': ['mediaId'],
    },
  },
};
