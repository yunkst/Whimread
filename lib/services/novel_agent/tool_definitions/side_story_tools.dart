/// Agent 工具定义：番外创作
library;

const createSideStoryTool = {
  'type': 'function',
  'function': {
    'name': 'create_side_story',
    'description': '创建一部番外（独立于主线的支线故事：有自己的章节列表与完整阅读'
        '体验，不混入主线正文、不出现在书架），挂载在锚点章之下。'
        '锚点章 = 用户当前正在阅读的章节（自动获取，无需传入）；用户不在'
        '阅读态时可由其指定章节，你传 anchorChapterPosition（当前小说的'
        '章节序号）。\n'
        '同一锚点 + 同一需求的重复调用会幂等找回已建番外（不会重复创建），'
        '因此续写已有番外前也请先调用本工具定位写入目标。\n'
        '创建成功后，逐章创作：在你的回复中直接写出该章完整正文'
        '（1500~3000 字），然后调用 save_side_story_chapter 保存'
        '（一次只写一章、保存一章）。',
    'parameters': <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'title': {
          'type': 'string',
          'description': '番外标题，4~10 字，像作品名（如《闺蜜往事》）',
        },
        'requirement': {
          'type': 'string',
          'description': '番外需求（用户原话的忠实转述：剧情走向/涉及人物/'
              '时间背景等）。写入番外描述用于幂等找回，建议总是携带',
        },
        'anchorChapterPosition': {
          'type': 'integer',
          'description': '可选。锚点章在当前小说中的位置（1-based，来自 '
              'list_chapters）。用户正在阅读时不传——锚点自动取当前阅读章',
        },
      },
      'required': ['title'],
    },
  },
};

const saveSideStoryChapterTool = {
  'type': 'function',
  'function': {
    'name': 'save_side_story_chapter',
    'description': '保存一章番外正文（写入当前会话已定位的番外，不影响正篇章节）。'
        '你必须在调用前的回复中已经完整写出该章全部正文（1500~3000 字），'
        '然后把同一段正文逐字作为 content 传入。本工具只负责校验与落库，'
        '不会生成任何内容；content 低于 300 字、含 JSON 结构包装都会被拒绝。'
        '必须先 create_side_story 定位写入目标。\n'
        '注意与 save_chapter 的分工：save_chapter 写正篇，本工具写番外。',
    'parameters': <String, dynamic>{
      'type': 'object',
      'properties': {
        'position': {
          'type': 'integer',
          'description': '章节在番外内的序号（1 起连续递增；'
              '工具结果里的 sideStoryChapterCount 可校准下一章位置）',
        },
        'title': {
          'type': 'string',
          'description': '章节标题。不传时默认使用「第 {position} 章」。',
        },
        'content': {
          'type': 'string',
          'description': '番外章节正文全文。必须与你在回复中已经写出的正文逐字一致'
              '（含段落换行）。纯文本散文，禁止 JSON/代码块包装。',
        },
      },
      'required': ['position', 'content'],
    },
  },
};

const listSideStoriesTool = {
  'type': 'function',
  'function': {
    'name': 'list_side_stories',
    'description': '列出当前小说的全部番外（标题/章数/字数/锚点章/需求描述）。'
        '用户询问已有番外、或创作前想避免重复时使用。',
    'parameters': <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{},
      'required': <String>[],
    },
  },
};
