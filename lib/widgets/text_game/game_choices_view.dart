import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';
import '../../screens/text_game/game_transcript_projector.dart';

/// 选项段（按钮组；历史选项置灰，已选标记 ✓）
///
/// [animate] 时按钮按顺序错峰上滑淡入（回合结束时"选项抵达"的反馈）。
/// 只播一次：游玩页按 toolCallId 记账，播完经 [onAnimated] 标记，
/// 之后滚动重建/历史回放直接静态（animate=false）。
class GameChoicesView extends StatefulWidget {
  final GameChoices choices;

  /// 点选回调（null = 不可点，纯展示）
  final void Function(GameChoice choice)? onSelected;

  /// 回溯回调（仅带锚点的历史选项组由游玩页提供：回到此节点重新选择）
  final VoidCallback? onRollback;

  /// 入场动画（首展一次）
  final bool animate;

  /// 动画播完回调（页面据此标记已播，防重播）
  final VoidCallback? onAnimated;

  const GameChoicesView({
    super.key,
    required this.choices,
    this.onSelected,
    this.onRollback,
    this.animate = false,
    this.onAnimated,
  });

  @override
  State<GameChoicesView> createState() => _GameChoicesViewState();
}

class _GameChoicesViewState extends State<GameChoicesView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: AppMotion.layer + AppMotion.fast,
  )..addStatusListener(_onStatus);

  /// 是否真的播过动画（静态模式手动置 value=1 也会发出 completed 状态，
  /// 不能据此回调 onAnimated）
  late final bool _played = widget.animate;

  @override
  void initState() {
    super.initState();
    if (widget.animate) {
      _ctrl.forward();
    } else {
      _ctrl.value = 1; // 静态直出
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _played) {
      widget.onAnimated?.call();
    }
  }

  /// 第 i 项的错峰区间（每项 0.16 递进、单项占 0.66，总时长内收敛）
  Animation<double> _itemCurve(int i) {
    final start = i * 0.16;
    return CurvedAnimation(
      parent: _ctrl,
      curve: Interval(start, (start + 0.66).clamp(0.0, 1.0),
          curve: Curves.easeOutCubic),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final choices = widget.choices;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final c in choices.choices)
            FadeTransition(
              opacity: _itemCurve(choices.choices.indexOf(c)),
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.22),
                  end: Offset.zero,
                ).animate(_itemCurve(choices.choices.indexOf(c))),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: OutlinedButton(
                    onPressed: widget.onSelected == null || !choices.active
                        ? null
                        : () => widget.onSelected!(c),
                    style: OutlinedButton.styleFrom(
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (choices.chosenLabel == c.label) ...[
                              Icon(Icons.check_circle,
                                  size: 16, color: theme.colorScheme.primary),
                              const SizedBox(width: 6),
                            ],
                            Expanded(
                              child: Text(
                                c.label,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (c.hint != null && c.hint!.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              c.hint!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.outline,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (widget.onRollback != null)
            TextButton.icon(
              onPressed: widget.onRollback,
              style: TextButton.styleFrom(
                alignment: Alignment.centerLeft,
                visualDensity: VisualDensity.compact,
                foregroundColor: theme.colorScheme.outline,
              ),
              icon: const Icon(Icons.history, size: 16),
              label: Text(
                '回溯到这一步',
                style: theme.textTheme.labelMedium
                    ?.copyWith(color: theme.colorScheme.outline),
              ),
            ),
        ],
      ),
    );
  }
}
