/// UI 2.0 筛选 chip（design/ui-redesign-v4.html · 04 组件库）
///
/// 书架筛选 / 排序等横向 chips。选中态墨底纸字，未选中描边。
library;

import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';

/// 筛选 chip
class WhChip extends StatelessWidget {
  /// 文案
  final String label;

  /// 右侧小计数（可选，如「全部 12」）
  final String? count;

  /// 选中态
  final bool selected;

  /// 点击回调
  final VoidCallback? onTap;

  const WhChip({
    super.key,
    required this.label,
    this.count,
    this.selected = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final AppColors c = context.appColors;
    return Semantics(
      button: true,
      selected: selected,
      enabled: onTap != null,
      label: count == null ? label : '$label，$count',
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: selected ? c.ink : Colors.transparent,
        shape: StadiumBorder(
          side: BorderSide(color: selected ? c.ink : c.line2),
        ),
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: AnimatedContainer(
              duration: AppMotion.fast,
              curve: AppMotion.emphasized,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              alignment: Alignment.center,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: AppTypography.label.copyWith(
                      fontSize: 12.5,
                      color: selected ? c.surface : c.ink2,
                    ),
                  ),
                  if (count != null) ...[
                    const SizedBox(width: 5),
                    Text(
                      count!,
                      style: TextStyle(
                        fontSize: 11,
                        color: selected
                            ? c.surface.withValues(alpha: 0.7)
                            : c.ink3,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
