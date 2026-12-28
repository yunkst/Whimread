/// Agent 工具定义（OpenAI Function Calling schema）
///
/// 上下文驱动设计：所有工具不再接受 novelId，而是作用于"当前小说"。
/// - `list_novels` 用于发现书架上的小说
/// - `select_novel` 用于切换当前小说
/// - 章节定位使用 `position`（list_chapters 返回的连续 1-based 顺序号），
///   读 / 写 / 创建章节均通过 position 定位，不暴露真实 chapterId
/// - 角色定位使用 `name`（list_characters 返回的名字），不暴露真实 characterId
/// - 章节写入分两类：
///   - save_chapter 是「哑保存」工具：Agent 在回复中直接写出整章正文后调用它
///     落库（带 300 字长度下限防截断）。正文生成发生在 Agent 会话内，天然
///     携带完整上下文（锚点章/需求/人物卡/大纲/已写章节）。
///   - rewrite_chapter 走 LLM 生成流程：组合「原文 + 修改要求 + 前一章末尾 +
///     人物卡 + 写作技巧 + AI 作家设定」为提示词，调用 LLM 产出整章正文后入库；
///     只回传元信息，并在聊天窗口渲染跳转入口。
///   - update_chapter_content 走精确字符串替换（oldString→newString，复用 9 重容错
///     匹配器），不调 LLM；适合错别字、段落替换、对话润色等局部修改。
library;

import 'tool_definitions/novel_tools.dart';
import 'tool_definitions/chapter_tools.dart';
import 'tool_definitions/character_tools.dart';
import 'tool_definitions/outline_tools.dart';
import 'tool_definitions/prompt_tools.dart';
import 'tool_definitions/media_tools.dart';
import 'tool_definitions/text_game_tools.dart';
import 'tool_definitions/subagent_tools.dart';
import 'tool_definitions/interaction_tools.dart';
import 'tool_definitions/side_story_tools.dart';

class AgentTools {
  AgentTools._();

  /// 全部工具定义
  static const List<Map<String, dynamic>> allTools = [
    // ===== 小说导航 =====
    listNovelsTool,
    selectNovelTool,
    createNovelTool,
    // ===== 章节读取 =====
    readChapterContentTool,
    listChaptersTool,
    searchInChaptersTool,
    // ===== 章节写入 =====
    saveChapterTool,
    updateChapterContentTool,
    rewriteChapterTool,
    deleteChapterTool,
    // ===== 角色 =====
    listCharactersTool,
    updateCharacterTool,
    createCharacterTool,
    deleteCharacterTool,
    // ===== 设定 / 大纲 =====
    getBackgroundSettingTool,
    updateBackgroundSettingTool,
    updateOutlineTool,
    writeOutlineTool,
    getOutlineTool,
    // ===== 小说封面 =====
    setNovelCoverTool,
    // ===== 写作技巧 =====
    listPromptTagsTool,
    getPromptTagTool,
    savePromptTagTool,
    deletePromptTagTool,
    // ===== 文生图（客户端本地引擎）=====
    listText2ImgModelsTool,
    createImagesTool,
    // ===== 文字游戏（创建 / 管理，游玩走专属页面）=====
    createTextGameTool,
    listTextGamesTool,
    updateTextGameTool,
    // ===== 子 Agent =====
    dispatchSubagentTool,
    // ===== 用户交互 =====
    askUserTool,
    // ===== 番外创作（主聊直接创作）=====
    createSideStoryTool,
    saveSideStoryChapterTool,
    listSideStoriesTool,
  ];

  /// 按白名单过滤工具定义（供 SubagentScenario 使用）
  ///
  /// - 自动剔除 `dispatch_subagent`（强制单层嵌套，子 Agent 不能再派子 Agent）
  /// - 自动剔除 `ask_user`（子 Agent 无聊天 UI，提问无人可答）
  /// - 忽略不存在的工具名
  /// - 空白名单返回空列表
  static List<Map<String, dynamic>> filterTools(List<String> allowed) {
    final allowedSet = allowed.toSet()
      ..remove('dispatch_subagent')
      ..remove('ask_user');
    if (allowedSet.isEmpty) return const <Map<String, dynamic>>[];
    return allTools
        .where((t) => allowedSet.contains(t['function']['name']))
        .toList(growable: false);
  }
}
