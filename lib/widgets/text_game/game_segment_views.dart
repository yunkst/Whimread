/// 文字游戏游玩页 — 游戏段渲染组件
///
/// 全新独立组件（不 import widgets/agent_chat/）：旁白（阅读器风格段落）、
/// 台词（角色名 + 对白排版）、场景插图（MediaView/占位/错误）、选项按钮、
/// 玩家输入。视觉走 Theme.colorScheme，跟随应用主题。
library;

import 'package:flutter/material.dart';

import '../character/avatar_media.dart';

export 'game_player_input_view.dart';
export 'game_scene_image_view.dart';
export 'game_choices_view.dart';
export 'game_dice_roll_view.dart';

/// 旁白段（阅读器风格：适中行高、无头像无标签）
class GameNarrationView extends StatelessWidget {
  final String text;

  const GameNarrationView({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyLarge?.copyWith(
      height: 1.7,
      color: theme.colorScheme.onSurface,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Text.rich(
        TextSpan(
          text: text,
          style: style,
        ),
      ),
    );
  }
}

/// 台词段（对话气泡：彩色角色名 + 角色头像 + 底色气泡）
///
/// 与旁白纯文本刻意拉开区分度（用户反馈 #10：人物行动/对话/旁白分不清）：
/// 台词永远带名字签和气泡底色，旁白始终是无装饰的阅读段落——玩家扫一眼
/// 就知道"谁在说话"。协议侧同步约束：speak 只放直接引语，动作神态走 narrate。
class GameDialogueView extends StatelessWidget {
  final String character;
  final String text;

  /// 角色头像 mediaId（null = 无头像，只渲染彩色名标签）
  final String? avatarMediaId;

  const GameDialogueView({
    super.key,
    required this.character,
    required this.text,
    this.avatarMediaId,
  });

  Color _nameColor(BuildContext context) {
    // 角色名按 hash 稳定取色（从预置调色板），同一角色恒同色
    const palette = [
      Color(0xFF7E57C2),
      Color(0xFF29B6F6),
      Color(0xFF26A69A),
      Color(0xFFEF6C00),
      Color(0xFFEC407A),
      Color(0xFF8D6E63),
      Color(0xFF5C6BC0),
      Color(0xFF66BB6A),
    ];
    return palette[character.hashCode.abs() % palette.length];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nameColor = _nameColor(context);
    final hasAvatar = avatarMediaId != null && avatarMediaId!.isNotEmpty;
    // 头像 24 + 间距 6：无头像时气泡与名字签左对齐，有头像时与名字文本对齐
    final bubbleIndent = hasAvatar ? 30.0 : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasAvatar)
                Container(
                  width: 24,
                  height: 24,
                  margin: const EdgeInsets.only(right: 6),
                  child: AvatarMedia(
                    mediaId: avatarMediaId,
                    name: character,
                    genderColor: nameColor,
                    fontSize: 12,
                    borderRadius: 12,
                  ),
                ),
              Text(
                character,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: nameColor,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Padding(
            padding: EdgeInsets.only(left: bubbleIndent),
            child: Container(
              // 不设 width：气泡按文本收缩（上限 0.82 屏宽），短台词不撑满
              constraints: BoxConstraints(
                maxWidth: MediaQuery.of(context).size.width * 0.82,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLow,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(4),
                  topRight: Radius.circular(14),
                  bottomLeft: Radius.circular(14),
                  bottomRight: Radius.circular(14),
                ),
              ),
              child: Text.rich(
                TextSpan(
                  text: text,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    height: 1.6,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
