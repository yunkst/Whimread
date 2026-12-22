/// UI 2.0 设置行 / 菜单行（design/ui-redesign-v4.html · 04 组件库）
///
/// 「我的」分组行、弹层菜单行统一用它：图标 + 标题 + 副标题 + trailing。
library;

import 'package:flutter/material.dart';

import '../../core/constants/app_spacing.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';

/// 设置行
class WhRow extends StatelessWidget {
  /// 行标题
  final String title;

  /// 副标题（可选小字）
  final String? sub;

  /// 前置图标（可选）
  final IconData? icon;

  /// 尾部控件（开关/文字/箭头），为空时若有 onTap 自动补右箭头
  final Widget? trailing;

  /// 整行点击
  final VoidCallback? onTap;

  /// 长按（可选）
  final VoidCallback? onLongPress;

  /// 危险行（标题染错误色，如「移出书架」）
  final bool danger;

  /// 前置图标着琥珀（AI 专属行，如「AI 供应商」）
  final bool amber;

  const WhRow({
    super.key,
    required this.title,
    this.sub,
    this.icon,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.danger = false,
    this.amber = false,
  });

  @override
  Widget build(BuildContext context) {
    final AppColors c = context.appColors;
    final Color titleColor = danger ? c.error : c.ink;
    final Widget content = Row(
      children: [
        if (icon != null) ...[
          Icon(icon,
              size: 19,
              color: danger
                  ? c.error
                  : amber
                      ? c.agentAccent
                      : c.ink2),
          const SizedBox(width: AppSpacing.md),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title,
                  style: AppTypography.body
                      .copyWith(fontWeight: FontWeight.w500, color: titleColor)),
              if (sub != null) ...[
                const SizedBox(height: 1),
                Text(sub!,
                    style: AppTypography.caption.copyWith(color: c.ink3)),
              ],
            ],
          ),
        ),
        if (trailing != null)
          trailing!
        else if (onTap != null)
          Icon(Icons.chevron_right_rounded, size: 20, color: c.ink3),
      ],
    );

    return MergeSemantics(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Container(
            constraints: const BoxConstraints(minHeight: AppSpacing.listItemHeight),
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg, vertical: 10),
            child: content,
          ),
        ),
      ),
    );
  }
}
