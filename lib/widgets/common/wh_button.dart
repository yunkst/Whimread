/// UI 2.0 基础按钮（design/ui-redesign-v4.html · 04 组件库）
///
/// 三种变体：
/// - [WhButtonVariant.primary] 墨底纸字：页面主操作（继续阅读等）
/// - [WhButtonVariant.amber] 琥珀底：AI 专属操作（琥珀色只给 AI）
/// - [WhButtonVariant.ghost] 描边：次级操作（取消/恢复默认）
library;

import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';
import '../../core/constants/app_radius.dart';
import '../../core/theme/app_colors.dart';

/// 按钮变体
enum WhButtonVariant { primary, amber, ghost }

/// 胶囊基础按钮
class WhButton extends StatelessWidget {
  /// 按钮文字
  final String label;

  /// 点击回调（null = 禁用态）
  final VoidCallback? onPressed;

  /// 变体
  final WhButtonVariant variant;

  /// 前置图标（可选，AI 按钮常带 ✦）
  final IconData? icon;

  /// 高度（默认 44；列表内紧凑按钮可传 36）
  final double height;

  /// 占满可用宽度（默认 true；行内小按钮传 false）
  final bool expand;

  const WhButton({
    super.key,
    required this.label,
    this.onPressed,
    this.variant = WhButtonVariant.primary,
    this.icon,
    this.height = 44,
    this.expand = true,
  });

  @override
  Widget build(BuildContext context) {
    final AppColors c = context.appColors;
    final bool enabled = onPressed != null;
    final (Color bg, Color fg, Color? outline) = switch (variant) {
      // 墨底纸字
      WhButtonVariant.primary => (c.ink, c.surface, null),
      // 琥珀 = AI 专属
      WhButtonVariant.amber => (c.accent2, Colors.white, null),
      // 描边
      WhButtonVariant.ghost => (Colors.transparent, c.ink, c.line2),
    };

    final Widget content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 17, color: fg),
          const SizedBox(width: 6),
        ],
        Text(
          label,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w600,
                height: 1.2,
                color: fg,
              ),
        ),
      ],
    );

    final effectiveHeight = height < 48 ? 48.0 : height;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: Material(
        color: enabled ? bg : bg.withValues(alpha: 0.45),
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.pillBr,
          side: outline == null
              ? BorderSide.none
              : BorderSide(
                  color: enabled ? outline : outline.withValues(alpha: .5)),
        ),
        child: InkWell(
          onTap: onPressed,
          borderRadius: AppRadius.pillBr,
          child: Container(
            height: effectiveHeight,
            padding: EdgeInsets.symmetric(horizontal: icon == null ? 16 : 14),
            alignment: Alignment.center,
            child: content,
          ),
        ),
      ),
    );
  }
}

/// 紧凑版（36 高，行内/工具条用）
class WhButtonSm extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final WhButtonVariant variant;
  final IconData? icon;

  const WhButtonSm({
    super.key,
    required this.label,
    this.onPressed,
    this.variant = WhButtonVariant.ghost,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return WhButton(
      label: label,
      onPressed: onPressed,
      variant: variant,
      icon: icon,
      height: 36,
      expand: false,
    );
  }
}

/// 带微交互时长反馈的按压缩比包装（供卡片等非按钮元素复用层级手感）
class WhPressScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;

  const WhPressScale({super.key, required this.child, this.onTap});

  @override
  State<WhPressScale> createState() => _WhPressScaleState();
}

class _WhPressScaleState extends State<WhPressScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown:
          widget.onTap == null ? null : (_) => setState(() => _down = true),
      onTapUp:
          widget.onTap == null ? null : (_) => setState(() => _down = false),
      onTapCancel:
          widget.onTap == null ? null : () => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down ? 0.97 : 1,
        duration: AppMotion.fast,
        curve: AppMotion.emphasized,
        child: widget.child,
      ),
    );
  }
}
