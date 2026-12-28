/// 高风险 Agent 工具的人工确认闸门。
///
/// 背景：网页/章节正文等不可信内容可能通过提示注入诱导模型调用
/// delete_chapter / delete_character 等破坏性工具。工具描述里的
/// "删除前请先确认" 只是提示词约束，不能作为安全边界；这里在 AgentLoop
/// 真正执行前强制经过 UI 确认（生产 main.dart 注册全局对话框 handler）。
///
/// 测试/无界面场景未注册 handler 时默认放行，保持既有 headless 行为；
/// 生产入口必定注册 handler（未注册或取不到 Navigator 时 fail-closed）。
library;

import 'dart:async';

import '../../utils/cancellation_token.dart';

/// 工具确认回调：返回 true 才允许执行；异常/取消按拒绝处理。
typedef ToolConfirmationHandler = Future<bool> Function(
  String toolName,
  Map<String, dynamic> arguments,
);

/// 可接收取消令牌的确认回调；生产入口注册此回调，旧测试/嵌入式调用继续用
/// [ToolConfirmationHandler]。
typedef CancellableToolConfirmationHandler = Future<bool> Function(
  String toolName,
  Map<String, dynamic> arguments,
  CancellationToken? cancellationToken,
);

class ToolConfirmation {
  ToolConfirmation._();

  /// 生产环境由 main.dart 注册；测试默认 null（放行）。
  static ToolConfirmationHandler? handler;
  static CancellableToolConfirmationHandler? cancellableHandler;

  /// 需要人工确认的破坏性工具名集合。
  static const Set<String> destructiveTools = {
    'delete_chapter',
    'delete_character',
    'delete_prompt_tag',
    'delete_outline',
    'delete_side_story',
  };

  /// 工具中文名（确认弹窗展示用）。
  static String displayName(String toolName) {
    switch (toolName) {
      case 'delete_chapter':
        return '删除章节';
      case 'delete_character':
        return '删除角色';
      case 'delete_prompt_tag':
        return '删除提示词标签';
      case 'delete_outline':
        return '删除大纲';
      case 'delete_side_story':
        return '删除番外';
      default:
        return toolName;
    }
  }

  static bool isDestructive(String toolName) =>
      destructiveTools.contains(toolName);

  static Future<bool> _cancellationFuture(CancellationToken token) async {
    if (token.isCancelled) return false;
    final completer = Completer<bool>();
    final unregister = token.register(() {
      if (!completer.isCompleted) completer.complete(false);
    });
    completer.future.whenComplete(unregister);
    return completer.future;
  }

  /// 请求用户确认；未注册 handler 返回 true（测试/headless 兼容）。
  /// 注册后异常或超时按拒绝（fail-closed）。
  static Future<bool> request(
    String toolName,
    Map<String, dynamic> arguments, {
    CancellationToken? cancellationToken,
  }) async {
    if (cancellationToken?.isCancelled == true) return false;
    if (!isDestructive(toolName)) return true;
    final cancellable = cancellableHandler;
    final h = handler;
    if (cancellable == null && h == null) return true;
    try {
      final pending = cancellable != null
          ? cancellable(toolName, arguments, cancellationToken)
          : h!(toolName, arguments);
      if (cancellationToken == null) return await pending;
      // 不让已关闭/迟到的确认结果恢复执行；也不等待永远不返回的 UI。
      final outcome = await Future.any<bool>([
        pending,
        _cancellationFuture(cancellationToken),
      ]);
      return !cancellationToken.isCancelled && outcome;
    } catch (_) {
      return false;
    }
  }
}
