/// Agent 工具定义：章节读取与写入
library;

const readChapterContentTool = {
  'type': 'function',
  'function': {
    'name': 'read_chapter_content',
    'description': '读取指定章节的完整正文内容。修改章节前应先调用此工具了解当前内容。'
        'position 来自 list_chapters 返回的 position 字段（1-based 顺序号）。'
        '默认读当前小说；传 sideStoryId 则读对应番外的第 position 章'
        '（position 按番外内章节序，来自 list_chapters(sideStoryId)）。',
    'parameters': {
      'type': 'object',
      'properties': {
        'position': {
          'type': 'integer',
          'description': '章节在目标小说（或番外）列表中的位置（1-based）。如不确定，请先调用 list_chapters。',
        },
        'sideStoryId': {
          'type': 'integer',
          'description': '可选。番外 ID（来自 list_side_stories / create_side_story）。'
              '传入后读取该番外的章节；不传则读当前小说。',
        },
      },
      'required': ['position'],
    },
  },
};

const listChaptersTool = {
  'type': 'function',
  'function': {
    'name': 'list_chapters',
    'description': '列出章节目录。默认列当前小说；传 sideStoryId 则列出对应番外的章节目录。'
        '返回的每个章节包含 position（1-based 顺序号）、title、chapterIndex 和 '
        'isCached。position 是其他章节操作工具的必填参数（对番外同样适用：'
        'read/update_chapter_content 传同一 sideStoryId 即按番外内 position 定位）。',
    'parameters': {
      'type': 'object',
      'properties': <String, dynamic>{
        'sideStoryId': {
          'type': 'integer',
          'description': '可选。番外 ID（来自 list_side_stories / create_side_story）。'
              '传入后列出该番外的章节；不传则列当前小说。',
        },
      },
      'required': <String>[],
    },
  },
};

const searchInChaptersTool = {
  'type': 'function',
  'function': {
    'name': 'search_in_chapters',
    'description': '在当前小说所有已缓存章节中搜索指定关键词，命中**正文或章节标题**任一即返回。'
        '正文命中时返回关键词周围约 80 字的上下文片段（带前后省略号），'
        '适合定位特定情节、道具、台词、设定。\n'
        '返回顶层包含 keyword、totalChaptersHit、totalMatches、truncated、'
        'truncatedChapters、count 等统计字段；每章返回 position、chapterTitle、'
        'matchCount（正文命中次数）、titleMatched（是否仅标题命中）、'
        'matchedText（关键词回显，仅标题命中时为章节标题）、'
        'snippets（上下文片段，仅标题命中时为空）。\n'
        '高频词（如主角名）会命中很多章节，建议用 positionFrom/positionTo 分段查询'
        '（每次 20-50 章），避免单次结果过大；position 来自 list_chapters。\n'
        '服务端对单次返回的章节数和片段数有兜底上限（分别为 50 章 / 每章 3 片段 / 全局 30'
        '片段），超量时通过 truncated / truncatedChapters 标记告知，请缩小范围或换更精确的'
        '关键词后重试。',
    'parameters': {
      'type': 'object',
      'properties': {
        'keyword': {
          'type': 'string',
          'description': '搜索关键词',
        },
        'positionFrom': {
          'type': 'integer',
          'description': '可选。搜索起始章节位置（1-based，含），来自 list_chapters 返回的 position。'
              '与 positionTo 配合使用以分段查询长小说。',
        },
        'positionTo': {
          'type': 'integer',
          'description': '可选。搜索结束章节位置（1-based，含）。须 >= positionFrom，否则报错。'
              '不传或只传一端时，另一端视为不限制。',
        },
      },
      'required': ['keyword'],
    },
  },
};

const saveChapterTool = {
  'type': 'function',
  'function': {
    'name': 'save_chapter',
    'description': '保存一个新章节。你必须在调用本工具之前的回复中已经完整写出该章全部正文，'
        '然后把同一段正文逐字作为 content 传入。\n'
        '本工具只负责校验与落库（插入到指定位置，原有章节自动后移），不会生成任何内容。\n'
        'position 来自 list_chapters 返回的 position 字段（1-based）；'
        '若 position = N+1（N 为当前章节数），则追加到末尾。\n'
        'content 低于 300 字会被拒绝（防截断）；正常章节正文应为 1500~3000 字。\n'
        '保存成功后，聊天窗口会出现可点击的跳转入口。',
    'parameters': {
      'type': 'object',
      'properties': {
        'position': {
          'type': 'integer',
          'description': '新章节要插入的位置（1-based）。例如 position=3 表示插入为第 3 章，'
              '原第 3 章及之后的章节自动后移。position = N+1 时追加到末尾。',
        },
        'title': {
          'type': 'string',
          'description': '章节标题。不传时默认使用「第 {position} 章」。',
        },
        'content': {
          'type': 'string',
          'description': '章节正文全文。必须与你在回复中已经写出的正文逐字一致'
              '（含段落换行），不要缩写、不要用「同上/省略」占位，'
              '不要混入标题或任何说明性文字。\n'
              '正文必须是纯文本散文，禁止用 JSON、代码块或键值对包装'
              '（会被 json_contaminated_content 拒绝）。',
        },
      },
      'required': ['position', 'content'],
    },
  },
};

const updateChapterContentTool = {
  'type': 'function',
  'function': {
    'name': 'update_chapter_content',
    'description': '对指定章节正文做精确字符串替换（局部修改，不调 LLM）。\n'
        'position 来自 list_chapters。会读取章节原文，把 oldString 替换为 newString 后保存。\n'
        '⚠️ 会覆盖原有内容；建议先用 read_chapter_content 了解当前内容，'
        '从其返回值中逐字复制 oldString（含缩进）。\n'
        '参数说明：\n'
        '- oldString：要被替换的原文片段（必须与 read_chapter_content 返回的内容一致）。\n'
        '- newString：替换后的内容（必须与 oldString 不同）。\n'
        '- replaceAll：可选，默认 false。true 表示替换所有匹配；false 时若 oldString 在正文中出现多次会报 ambiguous_match。\n'
        '失败情况：\n'
        '- oldString 找不到 → not_found。请用 read_chapter_content 返回的原文逐字复制。\n'
        '- oldString 多处且未设 replaceAll=true → ambiguous_match。请补更多上下文行让匹配唯一，或设 replaceAll=true。\n'
        '- 章节未缓存 → not_cached。\n'
        '- sideStoryId 不存在或不属于当前小说 → side_story_not_found。用 list_side_stories 获取合法 ID。\n'
        '默认改当前小说；传 sideStoryId 则 patch 对应番外的章节（调整番外内容的推荐路径：'
        'list_chapters(sideStoryId) → read_chapter_content(position, sideStoryId) 核对 → 本工具打补丁）。'
        '大范围重写、风格转换、结构调整请改用 rewrite_chapter（仅限当前小说）。',
    'parameters': {
      'type': 'object',
      'properties': {
        'position': {
          'type': 'integer',
          'description': '章节在目标小说（或番外）列表中的位置（1-based，从 list_chapters 获取）。',
        },
        'oldString': {
          'type': 'string',
          'description': '要被替换的原文片段',
        },
        'newString': {
          'type': 'string',
          'description': '替换后的内容（必须与 oldString 不同）。必须是纯文本散文片段，'
              '禁止用 JSON、代码块或键值对包装，不得包含 "oldString"、'
              '"position" 等工具参数结构（会被 json_contaminated_content 拒绝）。',
        },
        'replaceAll': {
          'type': 'boolean',
          'description': '是否替换所有匹配（默认 false）。',
        },
        'sideStoryId': {
          'type': 'integer',
          'description': '可选。番外 ID（来自 list_side_stories / create_side_story）。'
              '传入后 patch 该番外的章节；不传则改当前小说。',
        },
      },
      'required': ['position', 'oldString', 'newString'],
    },
  },
};

const rewriteChapterTool = {
  'type': 'function',
  'function': {
    'name': 'rewrite_chapter',
    'description': 'AI 重写指定章节的整章正文。\n'
        '本工具不会直接覆盖——它会读取章节原文，结合「修改要求」、「上一章正文'
        '（自动注入，最多末尾 5000 字，用于保持与前文细节一致）」、「人物卡」和「写作技巧」'
        '组合成提示词调用 LLM 重新生成整章正文，生成后自动保存并替换原内容。\n'
        '⚠️ 会覆盖原有内容；建议先用 read_chapter_content 了解当前内容。\n'
        'position 来自 list_chapters。生成完成后，聊天窗口会出现可点击的跳转入口。\n'
        '使用场景：大范围重写、风格转换、结构调整。\n'
        '只想精确改某段（错别字、段落替换、对话润色）请用 update_chapter_content，更省 token 且不跑偏。',
    'parameters': {
      'type': 'object',
      'properties': {
        'position': {
          'type': 'integer',
          'description': '章节在当前小说列表中的位置（1-based，从 list_chapters 获取）。',
        },
        'rewriteInstruction': {
          'type': 'string',
          'description': '修改要求（自然语言，尽量精简）。一两句话说明希望本章改成什么样即可，'
              '例如「把结尾改成开放式结局，增加环境描写」「让对话更紧凑」。'
              '不要把具体台词、对话展开、逐段情节大纲或成文内容写进指令——'
              '情节细节和对话由生成模型自由发挥，指令写得过细会束缚创作。',
        },
        'characterNames': {
          'type': 'array',
          'items': {'type': 'string'},
          'description': '参与本章的角色名字列表（如 ["李明","张薇"]）。'
              '这些人物的外貌、性格、背景设定将作为重写上下文。不传则不注入人物设定。',
        },
        'tagNames': {
          'type': 'array',
          'items': {'type': 'string'},
          'description': '要应用的写作技巧名称列表（如 ["赛博朋克","暗黑"]）。'
              '系统会从每个技巧随机抽取一条 prompt 文本拼入提示词。不传则不注入技巧。',
        },
      },
      'required': ['position', 'rewriteInstruction'],
    },
  },
};

const deleteChapterTool = {
  'type': 'function',
  'function': {
    'name': 'delete_chapter',
    'description': '删除当前小说的指定章节。\n'
        'position 来自 list_chapters。删除成功后，后续章节的 position 自动前移。\n'
        '⚠️ 破坏性操作：会同时删除章节元数据（novel_chapters）和缓存正文'
        '（chapter_cache），无法恢复。删除前请先与用户确认意图，'
        '建议先用 read_chapter_content 告知用户要删什么。\n'
        '使用场景：\n'
        '- 用户想删除某章（如写错/重写/合并到别章）\n'
        '- 清理重复或明显不满意的章节\n'
        '不适用：删除整本小说请用其他工具（暂无，请告知用户在书架页长按删除）。',
    'parameters': {
      'type': 'object',
      'properties': {
        'position': {
          'type': 'integer',
          'description': '要删除的章节位置（1-based，从 list_chapters 获取）。',
        },
      },
      'required': ['position'],
    },
  },
};
