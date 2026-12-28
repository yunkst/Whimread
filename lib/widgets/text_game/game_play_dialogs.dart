/// 文字游戏游玩页 — 回溯 / 重新开始确认对话框
library;

import 'package:flutter/material.dart';

import '../../models/text_game.dart';

/// 回溯确认：删除该选择点之后的剧情，回到此处重新决定。
/// 设定演化（角色近况/玩家状态）不随剧情回退。
Future<bool?> showGameRollbackConfirmDialog(BuildContext context) {
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('回溯到这一步'),
      content: const Text(
        '将删除这一步之后的所有剧情，回到该选择点重新决定（选项或自由输入均可）。\n\n'
        '此操作不可恢复；角色近况等设定演化不会回退。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('回溯'),
        ),
      ],
    ),
  );
}

/// 重新开始确认：清空本局剧情回到扉页，设定保留。
Future<bool?> showGameRestartConfirmDialog(
  BuildContext context,
  TextGame game,
) {
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('重新开始'),
      content: Text('清空「${game.title}」的全部剧情，回到「开始游戏」前？\n\n'
          '设定会保留：世界观、开场、参战角色、玩法规则与世界与剧情线条目'
          '不受影响。剧情记录删除后不可恢复；运行中的回合会先中断。'),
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
          child: const Text('重新开始'),
        ),
      ],
    ),
  );
}
