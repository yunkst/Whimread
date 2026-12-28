/// Agent 工具定义：用户交互
library;

/// ask_user — 向用户提问并暂停等待回答
///
/// 阻塞语义：executeTool 内 await 用户作答（见 WritingScenario 分支），
/// 用户点选/输入后答案作为 tool result 回灌 LLM，循环继续。
const askUserTool = {
  'type': 'function',
  'function': {
    'name': 'ask_user',
    'description': '向用户提问并暂停等待回答（用户会看到问题，点选候选或自行输入，'
        '答案会作为本工具结果返回给你）。适用于会实质影响产出、且无法通过'
        '工具自行查到的关键决策，例如：写作方向/题材基调、叙事视角、'
        '章节改写范围、角色命运走向、配图风格等。使用要点：\n'
        '- options 给出 2-6 个候选；多选场景把 multi_select 设为 true\n'
        '- 默认允许用户在候选之外自由输入（allow_free_text=true）；'
        '纯开放式问题可不传 options\n'
        '- 不要用本工具问你能用工具查到的信息（书架列表、章节内容等），'
        '也不要在同一轮连续追问多次',
    'parameters': <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'question': {
          'type': 'string',
          'description': '要问用户的问题，一句话说清背景与要决策的点',
        },
        'options': {
          'type': 'array',
          'description': '候选选项（2-6 个为宜）。每项支持两种形式：'
              '① 短语字符串，如 "后宫权斗"；'
              '② {"label": "后宫权斗", "description": "一句补充说明"} '
              '对象——label 是候选短语，description 是展示给用户的补充'
              '说明，两者都会原样显示。用户可单选（默认）、'
              '多选（multi_select=true）或自由输入',
          'items': {'type': 'string'},
        },
        'multi_select': {
          'type': 'boolean',
          'description': 'true=允许多选；默认 false 单选',
        },
        'allow_free_text': {
          'type': 'boolean',
          'description': '是否允许用户在选项之外自定义输入，默认 true',
        },
      },
      'required': ['question'],
    },
  },
};
