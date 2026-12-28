/// Agent 工具定义：文生图（客户端本地引擎）
library;

const listText2ImgModelsTool = {
  'type': 'function',
  'function': {
    'name': 'list_text2img_models',
    'description': '获取用户在本地管理的生图模型列表（用户在「设置 → 生图模型管理」'
        '下载/导入的 Local Dream 模型包）。'
        '返回每项的 name（作为 create_images 的 modelName 参数）、'
        'description（用户为该模型写的特点描述）、tags（结构化标签如'
        '"古风/写实/赛博朋克"）、是否默认、promptSkill（描述+标签摘要，'
        '是提示词写作技巧建议）。'
        '**你必须根据用户当前的需求语义，在 description/tags 中挑选最匹配的'
        '模型，把它的 name 作为 create_images 的 modelName 参数；**'
        '若用户提到风格/题材/用途关键词（"古风""写实""赛博朋克""人物特写"），'
        '优先匹配 tags 里有这些关键词的模型。'
        '如果返回的 models 数组为空，需要先引导用户去「设置 → 生图模型管理」'
        '导入模型后再调用本工具。',
    'parameters': {
      'type': 'object',
      'properties': <String, dynamic>{},
      'required': <String>[],
    },
  },
};

const createImagesTool = {
  'type': 'function',
  'function': {
    'name': 'create_images',
    'description': '根据提示词生成图片（本机 Local Dream 引擎）。\n'
        '生图耗时长（数十秒/张），请耐心等待；'
        '聊天窗口会出现图片画廊展示结果。\n'
        '使用场景：\n'
        '- 用户想看某角色/场景的视觉化呈现\n'
        '- 为角色生成形象图（传 character 参数，自动入角色图集）\n'
        '- 为章节配插图\n'
        '- 探索人物外貌的具象化\n'
        'modelName 必须是 list_text2img_models 返回的某个模型 name（按用户'
        '需求语义挑最匹配 description/tags 的那个）；不传则使用默认模型。'
        '建议先调用 list_text2img_models 拿到 promptSkill，'
        '据此撰写 prompt 会显著提升出图质量（负向提示词已由模型预设，无需关心）。',
    'parameters': {
      'type': 'object',
      'properties': {
        'prompt': {
          'type': 'string',
          'description': '图片生成提示词（自然语言描述画面，建议含主体、服饰、场景、光影等）。'
              '英文技巧名效果通常更好，可中英混合。'
              '先调用 list_text2img_models 拿到 promptSkill 可获取针对性的写法建议。'
              '为角色生成时，把该角色的固定外貌特征（list_characters 返回的 '
              'facePrompts/bodyPrompts）写进 prompt，保证同角色形象一致。',
        },
        'count': {
          'type': 'integer',
          'description': '生成张数（1-4，默认 1）。多张图会以画廊形式展示，可左右切换。',
        },
        'modelName': {
          'type': 'string',
          'description': '模型名称（来自 list_text2img_models 的 name）。'
              '不传则使用默认模型（image_models.is_default=1 那条）。',
        },
        'character': {
          'type': 'string',
          'description': '角色名（当前小说中已存在的角色）。传入后生成的图片自动加入该角色'
              '图集。角色不存在会报 character_not_found，请按 list_characters '
              '返回的 name 传入。为角色生成形象图时应始终传此参数'
              '（角色的面部/身材提示词不会自动附加，需自行写进 prompt）。',
        },
        'aspect_ratio': {
          'type': 'string',
          'description': '画面比例（"宽:高"，如 "1:1"、"3:4"、"4:3"、"9:16"、"16:9"），'
              '默认 1:1。仅 SDXL 类模型生效（竖版人物用 3:4 或 9:16，'
              '风景/横幅用 16:9）；SD1.5 模型忽略此参数恒为 1:1。',
        },
      },
      'required': ['prompt'],
    },
  },
};
