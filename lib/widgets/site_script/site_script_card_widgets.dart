import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// 脚本槽位状态标签（目录脚本/内容脚本/已停用）
class SiteScriptChip extends StatelessWidget {
  final String label;
  final bool hasScript;
  final Color? color;

  const SiteScriptChip({
    super.key,
    required this.label,
    required this.hasScript,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final appColors = context.appColors;
    final colorScheme = Theme.of(context).colorScheme;
    final effectiveColor =
        color ?? (hasScript ? appColors.success : colorScheme.outline);
    final effectiveContainer = color != null
        ? color!.withValues(alpha: 0.12)
        : hasScript
            ? appColors.successContainer
            : colorScheme.surfaceContainerHighest;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: effectiveContainer,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: effectiveColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            color != null
                ? Icons.circle
                : (hasScript ? Icons.check : Icons.close),
            size: color != null ? 6 : 12,
            color: effectiveColor,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              color: color != null
                  ? effectiveColor
                  : hasScript
                      ? appColors.onSuccessContainer
                      : colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 卡片底部操作按钮（查看/改名/验证/停用启用/删除）
class SiteScriptActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  const SiteScriptActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveColor = color ?? Theme.of(context).colorScheme.primary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: effectiveColor),
            const SizedBox(width: 3),
            Text(
              label,
              style: TextStyle(fontSize: 12, color: effectiveColor),
            ),
          ],
        ),
      ),
    );
  }
}
