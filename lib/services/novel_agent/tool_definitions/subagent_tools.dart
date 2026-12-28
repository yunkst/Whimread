/// Agent 工具定义：子 Agent
library;

const dispatchSubagentTool = {
  'type': 'function',
  'function': {
    'name': 'dispatch_subagent',
    'description': '派出一个子 Agent 独立执行子任务，适用于可拆分的复杂工作（如梳理大量章节的人物关系、'
        '分卷总结大纲）。子 Agent 只能使用 allowed_tools 列表中的工具，无法继续派子 Agent。\n'
        '使用要点：\n'
        '- task 要足够具体，让子 Agent 能独立完成\n'
        '- allowed_tools 只放子 Agent 真正需要的工具\n'
        '- 同一轮可派多个 dispatch_subagent 并行执行\n'
        '- 子 Agent 完成后返回结构化 Markdown 总结',
    'parameters': {
      'type': 'object',
      'properties': {
        'task': {
          'type': 'string',
          'description': '交给子 Agent 的任务说明，例如：'
              '"请阅读第1-30章并梳理主要人物关系，输出每个人物的出场章节和关系。"',
        },
        'allowed_tools': {
          'type': 'array',
          'items': {'type': 'string'},
          'description': '子 Agent 可调用的工具名白名单。必须从当前可用工具中选择，'
              '不能包含 dispatch_subagent（子 Agent 不能再派子 Agent）。',
        },
      },
      'required': ['task', 'allowed_tools'],
    },
  },
};
