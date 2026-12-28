/// 工具级重试的幂等白名单。
///
/// 写库、删除、创建、图片生成和状态选择工具默认禁止直接重试：第一次请求
/// 可能已成功，只是响应丢失，直接重放会重复写入。只有明确只读的工具允许
/// UI/会话层直接重试；新增可重试工具必须在这里显式声明。
class ToolRetryPolicy {
  const ToolRetryPolicy._();

  static const Set<String> readOnlyTools = {
    'list_novels',
    'list_chapters',
    'read_chapter_content',
    'search_in_chapters',
    'list_characters',
    'get_outline',
    'get_background_setting',
    'list_prompt_tags',
    'get_prompt_tag',
    'list_side_stories',
  };

  static bool canRetry(String toolName) => readOnlyTools.contains(toolName);

  static String rejectionMessage(String toolName) =>
      '工具 $toolName 非幂等，不能直接重试；请确认首次执行结果后重新发起操作';
}
