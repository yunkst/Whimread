/// 按标注重写章节场景 — 阅读页段落标注驱动的局部改写 Agent
///
/// 从早期 headless 版 AnnotationRewriteAgent 演化为正式 AgentScenario，
/// 由 NovelAgentService → AgentLoop 驱动，改写过程（读章/替换/思考）通过
/// 全局事件流进入 ScenarioSession，可在 agent 对话窗口完整查看。
///
/// 锁定设计（与 headless 版一致）：
/// - 目标绑定：小说 URL + 章节 URL + 章节列表 position 全部来自构造时注入的
///   [AnnotationRewriteTarget]（经 AgentScenarioContext.rewriteTarget 传递），
///   LLM 看到的工具 schema 不含任何标识参数，物理上无法触达其它章节。
/// - 最小工具面：5 个工具
///   - `read_chapter_content`   —— 读取当前章节正文
///   - `update_chapter_content` —— 对当前章节做精确字符串替换
///   - `list_chapters`          —— 查看当前小说的章节列表（context）
///   - `list_prompt_tags`       —— 写作技巧列表（只读，复用 PromptTagExecutor）
///   - `get_prompt_tag`         —— 写作技巧完整提示词（只读）
/// - 写库后即时刷前端：每次成功替换后调 [chapterContentStateNotifierProvider]，
///   阅读页 ref.watch 自动重建 → 触发段落级延迟揭示动画。仅当阅读页当前
///   展示的正是被改写章节时才写入，防止把用户正在看的其它章节内容顶掉。
/// - 写版本快照：source='ai_rewrite'，复用「版本历史」还原能力。
/// - 成功 update 次数累计在 [successfulUpdateCount]，供会话层判定改写结果。
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/chapter_mutation_provider.dart';
import '../../../core/providers/database_providers.dart';
import '../../../core/providers/reader_state_providers.dart';
import '../../logger_service.dart';
import '../../preferences_service.dart';
import '../agent_scenario.dart';
import '../outline_replacer.dart';
import '../tool_executor/prompt_tag_executor.dart';
import '../../../utils/content_sanitizer.dart';

class AnnotationRewriteScenario
    with AgentScenarioCleanupMixin
    implements AgentScenario {
  final Ref _ref;
  final AnnotationRewriteTarget _target;

  AnnotationRewriteScenario(this._ref, this._target);

  @override
  String get id => ScenarioIds.annotationRewrite;

  @override
  String get displayName => '按标注重写';

  /// 本次运行中成功写库的 update_chapter_content 次数。
  /// ScenarioSession 在回合结束后据此生成 AnnotationRewriteOutcome。
  int successfulUpdateCount = 0;

  @override
  List<Map<String, dynamic>> get tools => const [
        _kReadChapterContentTool,
        _kUpdateChapterContentTool,
        _kListChaptersTool,
        _kListPromptTagsTool,
        _kGetPromptTagTool,
      ];

  // 经验记忆与作家设定：只读注入 system prompt。本场景没有 patch_memory 工具，
  // 不写记忆；记忆按场景隔离存储，这里复用写作场景（writing）沉淀的经验记忆。
  // NovelAgentService 在 buildSystemPrompt 前调用 getMemories 预热缓存，
  // 使同步的 prompt 构建零 IO；加载失败降级为空，不阻断改写。
  List<String> _memories = const [];
  String _writerPrompt = '';

  @override
  Future<List<String>> getMemories() async {
    try {
      _memories = await _ref
          .read(agentMemoryRepositoryProvider)
          .getAllByScenario(ScenarioIds.writing);
    } catch (e, stackTrace) {
      _memories = const [];
      LoggerService.instance.e(
        '标注重写加载经验记忆失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.ai,
        tags: ['agent', 'rewrite', 'get_memories', 'failed'],
      );
    }
    try {
      final raw =
          await PreferencesService.instance.getString('ai_writer_prompt');
      _writerPrompt = raw.trim();
    } catch (e, stackTrace) {
      _writerPrompt = '';
      LoggerService.instance.e(
        '标注重写加载作家设定失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.ai,
        tags: ['agent', 'rewrite', 'get_writer_prompt', 'failed'],
      );
    }
    return _memories;
  }

  @override
  Future<String?> onNoToolCalls(List<ChatMessage> messages) async => null;

  @override
  Future<MemoryPatchResult> patchMemory(int? index, String newText) async =>
      MemoryPatchResult.error('patch_memory 在当前场景不可用', const []);

  // ============================== 系统提示词 ==============================

  @override
  String buildSystemPrompt(AgentScenarioContext context) {
    final annotations = _target.annotations;
    final annotationList = annotations
        .map((a) =>
            '- 第 ${a.paragraphIndex + 1} 段（"${a.paragraphPreview}"）：${a.content}')
        .join('\n');

    final writerSection = _writerPrompt.isEmpty
        ? ''
        : '\n## 作家设定（用户配置的作者人设，改写落笔必须遵循）\n'
            '$_writerPrompt\n';
    final memorySection = _memories.isEmpty
        ? ''
        : '\n## 经验记忆（写作助手沉淀的经验，只读参考，本场景不能修改）\n'
            '${_memories.asMap().entries.map((e) => '[${e.key + 1}] ${e.value}').join('\n')}\n';

    return '''你是按标注重写章节的 Agent。用户在阅读时对若干段落写下了批注，这些批注表达的是用户对这一章的修改意图。你的任务：调用工具改写当前章节正文，让章节符合批注意图。
$writerSection
## 关键理解
- 批注不是"只改被标注的那一段"的指令。它往往牵动上下文：伏笔要提前埋、后文要跟着圆、节奏和章节走向可能需要调整。
- 你需要通读全章，判断批注意图波及的范围，然后一并修改受影响的段落（包括标注段本身、它的前后文、以及为保持连贯必须联动的其它段落）。
- 与批注无关、且不受改动影响的内容保持原样，不要为了改而改。

## 写作技巧（动笔前必读）
- 标注说明"改什么"，写作技巧约束"怎么改"。改写前先调用 `list_prompt_tags` 查看用户的写作技巧库。
- 与本次改写相关的技巧（对话/描写/节奏/风格/情节等），用 `get_prompt_tag` 读取完整提示词，并在替换文本时结合这些技巧落笔，保证改出的文字符合用户的写作偏好，而不是平淡的功能性改写。
- 技巧与本次改动无关时不必强行套用。
$memorySection
## 规则
1. **必须先用 `read_chapter_content` 读取章节原文**，再决定改写方案；需要了解全书的章节脉络时可用 `list_chapters`。
2. 改写通过 `update_chapter_content(oldString, newString)` 完成精确字符串替换。每次替换的 oldString 必须与 read_chapter_content 返回内容逐字一致，且包含完整的待改写段落（含换行）。
3. 多个不相邻的修改拆成多次替换调用，不要一次替换过大的范围。
4. 不创建/删除章节，不调用任何写场景插图/改人物/改大纲/媒体等工具。
5. 完成所有改写后，无需调用工具直接输出简短总结结束（loop 看到无 tool_calls 即终止）。

## 工具说明
- `read_chapter_content()`：读取本章节正文（无需参数）
- `update_chapter_content(oldString, newString, replaceAll?)`：在本章节内替换（无需章节标识）
- `list_chapters()`：查看当前小说的章节列表（仅供了解上下文）
- `list_prompt_tags(categoryName?)`：查看写作技巧列表（分类 + 名称 + 使用场景）
- `get_prompt_tag(id?|name?)`：查看某条写作技巧的完整提示词

## 当前任务
- 小说：《${_target.novelTitle}》
- 章节：${_target.chapterTitle}（已锁定，整个会话只能改这一章）
- 用户标注（${annotations.length} 条）：
$annotationList

先读全文，规划需要联动的修改范围；查看并选取相关写作技巧；再逐段替换；完成后输出一句简短总结。
''';
  }

  // ============================== 工具实现（绑定到 target） ==============================

  Future<String> _readChapterContent() async {
    final repo = _ref.read(chapterRepositoryProvider);
    final content = await repo.getCachedChapter(_target.chapterUrl);
    if (content == null || content.isEmpty) {
      LoggerService.instance.w(
        '标注重写 read_chapter_content: 章节未缓存 url=${_target.chapterUrl}',
        category: LogCategory.ai,
        tags: ['agent', 'rewrite', 'read', 'not_cached'],
      );
      return jsonEncode({
        'error': 'not_cached',
        'message': '当前章节内容尚未缓存，请先在阅读页加载章节。',
      });
    }
    return content;
  }

  /// 精确字符串替换并写库（source='ai_rewrite'）。成功后即时刷新前端内容状态。
  ///
  /// 入参防御与主聊 update_chapter_content 对齐（闸门细节见
  /// chapter_write_executor.updateChapterContent 的同款注释）：
  /// 1) [unescapeJsonEscapeSequences] 还原字面转义序列（反馈 #4 根因）
  /// 2) [ContentSanitizer.detectJsonContamination] 只查 newString（反馈 #16
  ///    根治防线；oldString 必须与原文逐字匹配，绝不过检测/净化）
  /// 3) [ContentSanitizer.sanitize] 剥掉模型混入的 markdown 标记
  /// 4) [replaceOutlineSnippet] 9 重容错匹配（替代裸 contains/replaceFirst）
  /// 5) ai_rewrite 版本快照写库
  Future<String> _updateChapterContent(Map<String, dynamic> args) async {
    final rawOldString = args['oldString'];
    final rawNewString = args['newString'];
    final replaceAll = args['replaceAll'] == true;

    if (rawOldString is! String || rawOldString.isEmpty) {
      return jsonEncode({
        'error': 'invalid_args',
        'message': 'oldString 必须是非空字符串。',
      });
    }
    if (rawNewString is! String) {
      return jsonEncode({
        'error': 'invalid_args',
        'message': 'newString 必须是字符串。',
      });
    }

    // 入参清洗：LLM 复制 read 返回内容时常把字面 `\n` / `\"` 透传进参，
    // 统一还原为真字符，保证匹配与落库的都是真字符。
    final oldString = unescapeJsonEscapeSequences(rawOldString);
    final newString = unescapeJsonEscapeSequences(rawNewString);

    if (oldString == newString) {
      return jsonEncode({
        'error': 'no_change',
        'message': 'newString 与 oldString 相同，跳过。',
      });
    }

    // JSON 污染检测：入参 JSON 结构错乱时 newString 会吞进工具调用结构
    // 尾巴，拒写并引导重写，垃圾不得入库（oldString 不查，避免把必须
    // 逐字匹配的原文误拦）。
    final contamination = ContentSanitizer.detectJsonContamination(newString);
    if (contamination != null) {
      LoggerService.instance.w(
        '工具引导错误: annotation update_chapter_content json_contaminated '
        'shape=$contamination newStringLength=${newString.length}',
        category: LogCategory.ai,
        tags: ['agent', 'rewrite', 'update', 'json_contaminated'],
      );
      return jsonEncode({
        'error': 'json_contaminated_content',
        'message': 'newString 中检测到 JSON 结构（$contamination）。正文必须是纯文本散文，'
            '禁止用 JSON、代码块或键值对包装，不得包含 "oldString"、"position" '
            '等任何工具参数结构。请把替换后的正文直接写成叙述性文字，'
            '重新调用本工具。',
      });
    }

    // 替换片段过净化器：剥掉模型可能混入的 markdown 标记后再替换入正文。
    final sanitizedNewString = ContentSanitizer.sanitize(newString);

    final repo = _ref.read(chapterRepositoryProvider);
    final current = await repo.getCachedChapter(_target.chapterUrl);
    if (current == null || current.isEmpty) {
      return jsonEncode({
        'error': 'not_cached',
        'message': '当前章节内容尚未缓存。',
      });
    }

    // 9 重容错匹配：精确命中优先，依次退到行修剪/块锚点/空白归一化等
    // 8 档归一化救匹配——反馈 #4 场景（模型复制的 oldString 带着字面
    // 转义或多余空白）在此被救回。
    String updatedContent;
    try {
      updatedContent = replaceOutlineSnippet(
        content: current,
        oldString: oldString,
        newString: sanitizedNewString,
        replaceAll: replaceAll,
      );
    } on OutlineEditException catch (e) {
      final errorCode = e.reason == 'ambiguous' ? 'ambiguous_match' : 'not_found';
      LoggerService.instance.w(
        '标注重写 update_chapter_content 失败: $errorCode '
        'chapter=${_target.chapterTitle}',
        category: LogCategory.ai,
        tags: ['agent', 'rewrite', 'update', errorCode],
      );
      return jsonEncode({
        'error': errorCode,
        'message': errorCode == 'not_found'
            ? 'oldString 在原文中未找到，无法替换。请先用 read_chapter_content 核对原文。'
            : 'oldString 在原文中出现多处，请补更多上下文行让匹配唯一，或设 replaceAll=true。',
      });
    }

    // 写库：source='ai_rewrite' → 版本历史打 ai_rewrite 标签，支持还原。
    final mutation = _ref.read(chapterMutationProvider.notifier);
    final affected = await mutation.updateChapterContent(
      _target.chapterUrl,
      updatedContent,
      source: 'ai_rewrite',
      novelUrl: _target.novelUrl,
    );
    if (affected <= 0) {
      return jsonEncode({
        'error': 'write_failed',
        'message': '写库失败，请稍后重试。',
      });
    }

    // 即时刷新前端内容：让阅读页触发段落级延迟揭示动画。
    // setContent 是同步写入；下游 ref.watch 会在下一帧重建 ListView。
    //
    // ⚠️ 章节守卫：chapterContentState 是全局单例，反映的是阅读页"当前正在
    // 展示"的章节。若用户在改写运行期间切到了别的章节（原地换章不换页面），
    // 无脑写入会把被改写章节的文本顶掉用户正在看的正文——跨章节污染。
    // 此时只写库，用户重新进入被改写章节时自然会读到新内容。
    final contentState = _ref.read(chapterContentStateNotifierProvider);
    if (contentState.currentChapter?.url == _target.chapterUrl) {
      _ref
          .read(chapterContentStateNotifierProvider.notifier)
          .setContent(updatedContent);
    } else {
      LoggerService.instance.d(
        '标注重写 update_chapter_content: 阅读页已切离目标章节'
        '(current=${contentState.currentChapter?.url ?? 'null'})，跳过前端刷新',
        category: LogCategory.ai,
        tags: ['agent', 'rewrite', 'update', 'skip_refresh'],
      );
    }
    successfulUpdateCount++;

    LoggerService.instance.i(
      '标注重写 update_chapter_content 成功: chapter=${_target.chapterTitle} '
      'oldLen=${oldString.length} newLen=${newString.length} '
      'replaceAll=$replaceAll affected=$affected',
      category: LogCategory.ai,
      tags: ['agent', 'rewrite', 'update'],
    );

    return jsonEncode({
      'success': true,
      'message': '已替换并写库。',
      'oldStringLength': oldString.length,
      'newStringLength': newString.length,
    });
  }

  /// list_chapters：当前小说的章节列表（agent 上下文用，不会被改写）
  Future<String> _listChapters() async {
    final repo = _ref.read(chapterRepositoryProvider);
    final chapters = await repo.getCachedNovelChapters(_target.novelUrl);
    final list = chapters.map((c) => {
          'position': c.chapterIndex != null
              ? (c.chapterIndex! + 1)
              : (chapters.indexOf(c) + 1),
          'title': c.title,
          'url': c.url,
          'isCached': c.isCached,
        }).toList();
    return jsonEncode({
      'chapters': list,
      'count': list.length,
      'note':
          '本会话仅可改写章节 position=${_target.lockedPosition}（"${_target.chapterTitle}"）。',
    });
  }

  // ============================== 工具调度 ==============================

  @override
  Future<String> executeTool(
    String name,
    Map<String, dynamic> args, {
    void Function(int generatedChars)? onProgress,
    String? toolCallId,
  }) async {
    switch (name) {
      case 'read_chapter_content':
        return _readChapterContent();
      case 'update_chapter_content':
        return _updateChapterContent(args);
      case 'list_chapters':
        return _listChapters();
      case 'list_prompt_tags':
        return await PromptTagExecutor(_ref).listPromptTags(args);
      case 'get_prompt_tag':
        return await PromptTagExecutor(_ref).getPromptTag(args);
      default:
        return jsonEncode({
          'error': 'unknown_tool',
          'message': '工具 $name 不在白名单内',
        });
    }
  }
}

// ============================== 工具定义（LLM 可见 schema） ==============================

const Map<String, dynamic> _kReadChapterContentTool = {
  'type': 'function',
  'function': {
    'name': 'read_chapter_content',
    'description':
        '读取当前被锁定章节的完整正文内容。修改前必须先调用此工具了解当前内容。'
        '返回的是章节原文（可能含换行）。',
    'parameters': {
      'type': 'object',
      'properties': <String, dynamic>{},
      'required': <String>[],
    },
  },
};

const Map<String, dynamic> _kUpdateChapterContentTool = {
  'type': 'function',
  'function': {
    'name': 'update_chapter_content',
    'description':
        '对当前被锁定章节的正文做精确字符串替换。'
        'oldString 必须是 read_chapter_content 返回内容中逐字一致的子串。'
        'oldString/newString 参数说明：\n'
        '- oldString：要被替换的原文片段（必须与 read_chapter_content 返回内容一致）\n'
        '- newString：替换后的内容（必须与 oldString 不同）\n'
        '- replaceAll：可选，默认 false。true 表示替换所有匹配；false 时若 oldString 在正文中出现多次会返回 ambiguous_match。\n'
        '失败情况：\n'
        '- oldString 找不到 → not_found\n'
        '- oldString 多处且未设 replaceAll=true → ambiguous_match\n'
        '成功后会立即刷新阅读页内容并保留版本快照（source=ai_rewrite，可走版本历史还原）。',
    'parameters': {
      'type': 'object',
      'properties': {
        'oldString': {
          'type': 'string',
          'description': '要被替换的原文片段',
        },
        'newString': {
          'type': 'string',
          'description': '替换后的内容',
        },
        'replaceAll': {
          'type': 'boolean',
          'description': '是否替换所有匹配（默认 false）',
        },
      },
      'required': ['oldString', 'newString'],
    },
  },
};

const Map<String, dynamic> _kListChaptersTool = {
  'type': 'function',
  'function': {
    'name': 'list_chapters',
    'description':
        '查看当前小说的所有章节目录（含 position、title、url、isCached）。'
        '注意：本会话已被锁定，只能改写单个章节——其它章节仅供了解上下文，不能修改。',
    'parameters': {
      'type': 'object',
      'properties': <String, dynamic>{},
      'required': <String>[],
    },
  },
};

/// 写作技巧列表（只读，执行复用 [PromptTagExecutor.listPromptTags]）
const Map<String, dynamic> _kListPromptTagsTool = {
  'type': 'function',
  'function': {
    'name': 'list_prompt_tags',
    'description':
        '获取用户的写作技巧列表，按分类分组返回（仅含 id、名称、使用场景，'
        '不含提示词正文）。改写前先调用此工具了解用户偏好哪些写作手法，'
        '与本次改写相关的技巧再用 get_prompt_tag 读取完整提示词。',
    'parameters': {
      'type': 'object',
      'properties': {
        'categoryName': {
          'type': 'string',
          'description': '分类名称筛选（如"风格"、"场景"、"人物"、"情节"）。不填返回全部。',
        },
      },
      'required': <String>[],
    },
  },
};

/// 写作技巧详情（只读，执行复用 [PromptTagExecutor.getPromptTag]）
const Map<String, dynamic> _kGetPromptTagTool = {
  'type': 'function',
  'function': {
    'name': 'get_prompt_tag',
    'description':
        '查看指定写作技巧的完整提示词（promptText）。'
        '传入 id（来自 list_prompt_tags）或 name 精确查看。'
        '改写文本前应先读取相关技巧，把技巧要求落实到替换出的文字上。',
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
