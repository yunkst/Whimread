import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';

/// 玩家输入段（右对齐气泡；animate=true 时上滑淡入）
class GamePlayerInputView extends StatefulWidget {
  final String text;

  /// 入场动画（仅本次会话新增的输入，页面重入的历史不播）
  final bool animate;

  const GamePlayerInputView({
    super.key,
    required this.text,
    this.animate = false,
  });

  @override
  State<GamePlayerInputView> createState() => _GamePlayerInputViewState();
}

class _GamePlayerInputViewState extends State<GamePlayerInputView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: AppMotion.base * 1.3,
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) {
      _ctrl.forward();
    } else {
      _ctrl.value = 1; // 静态直出（历史内容/动画已播）
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final curve = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: FadeTransition(
        opacity: curve,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.35),
            end: Offset.zero,
          ).animate(curve),
          child: Align(
            alignment: Alignment.centerRight,
            child: Container(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.of(context).size.width * 0.78,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                widget.text,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                  height: 1.5,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
