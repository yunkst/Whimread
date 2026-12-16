/// 文字游戏删除确认（管理页 / 游玩页共用）
///
/// 单一真理源：对话框文案、「运行中先中断该回合」的取消协议（避免向已
/// 删除会话继续写消息）、删库与列表失效全部在此收口——此前管理页与
/// 游玩页各有一份手写副本，删除协议变更需双改，漏改会产生「删了游戏
/// 但会话还在写库」的 bug。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/database_providers.dart'
    show textGameRepositoryProvider;
import '../../core/providers/scenario_sessions_provider.dart'
    show scenarioSessionsProvider;
import '../../core/providers/text_game_providers.dart' show textGamesProvider;
import '../../models/text_game.dart';
import '../../services/novel_agent/agent_scenario.dart' show ScenarioIds;

/// 弹确认框并删除 [game]。
///
/// 若被删游戏正在推进剧情（textGame 会话 id 匹配），先中断该回合再删。
/// [popAfter]=true 时删除成功后 pop 当前页（游玩页内删除后返回管理页）。
/// 用户取消则不做任何事。
Future<void> confirmDeleteGame(
  BuildContext context,
  WidgetRef ref,
  TextGame game, {
  bool popAfter = false,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('删除游戏'),
      content: Text('删除「${game.title}」？\n剧情记录将一并删除，不可恢复。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;

  final session = ref
      .read(scenarioSessionsProvider.notifier)
      .getIfExists(ScenarioIds.textGame);
  if (session != null && session.sessionId == game.chatSessionId) {
    await session.cancel();
    if (!context.mounted) return;
  }
  await ref.read(textGameRepositoryProvider).delete(game.id!);
  if (!context.mounted) return;
  ref.invalidate(textGamesProvider);
  if (popAfter) Navigator.of(context).pop();
}
