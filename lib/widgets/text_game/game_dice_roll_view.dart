import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';
import '../../screens/text_game/game_transcript_projector.dart';

/// 概率判定段（命运骰子卡）
///
/// 视觉三态：
/// - **判定中**（toolCompleted=false 且 live）：循环动画——骰子旋转、
///   分支高亮轮转、边框呼吸辉光；
/// - **揭晓**（完成且 animate=true）：一次性扫动——高亮沿分支快速轮转
///   减速（easeOutCubic）落定选中项：弹簧放大 + 主色辉光淡入；
/// - **静态**（animate=false / 中断 / 失败）：直接展示落定态或错误。
///
/// animate 由游玩页控制：首次揭晓播一次，onAnimated 回调后页面记住该
/// toolCallId，之后滚动重建/历史回放直接静态，动画不重播。
class GameDiceRollView extends StatefulWidget {
  final GameDiceRoll segment;

  /// 是否播揭晓动画（首展播一次）
  final bool animate;

  /// 揭晓动画播完回调（页面据此标记已播，防重播）
  final VoidCallback? onAnimated;

  const GameDiceRollView({
    super.key,
    required this.segment,
    this.animate = false,
    this.onAnimated,
  });

  @override
  State<GameDiceRollView> createState() => _GameDiceRollViewState();
}

class _GameDiceRollViewState extends State<GameDiceRollView>
    with TickerProviderStateMixin {
  /// 判定中循环（骰子旋转/分支轮转/边框呼吸）
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: AppMotion.layer * 4,
  );

  /// 揭晓扫动（一次性；0→1 播完回调 onAnimated）
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: AppMotion.layer * 5,
  )..addStatusListener(_onSweepStatus);

  /// 扫动进度（减速曲线）
  late final CurvedAnimation _sweepEase =
      CurvedAnimation(parent: _sweep, curve: Curves.easeOutCubic);

  /// 选中项弹簧放大（扫动后段：过冲回落到 1.03）
  late final Animation<double> _pop = TweenSequence<double>([
    TweenSequenceItem(
      tween:
          Tween(begin: 1.0, end: 1.16).chain(CurveTween(curve: Curves.easeOut)),
      weight: 0.45,
    ),
    TweenSequenceItem(
      tween: Tween(begin: 1.16, end: 1.03)
          .chain(CurveTween(curve: Curves.easeInOut)),
      weight: 0.55,
    ),
  ]).animate(
    CurvedAnimation(parent: _sweep, curve: const Interval(0.68, 1.0)),
  );

  /// 选中项辉光淡入（扫动后段）
  late final Animation<double> _glow = CurvedAnimation(
    parent: _sweep,
    curve: const Interval(0.6, 0.92, curve: Curves.easeOut),
  );

  bool get _isRolling => !widget.segment.toolCompleted && widget.segment.live;

  @override
  void initState() {
    super.initState();
    if (_isRolling) {
      _loop.repeat();
    } else {
      _startSweepIfNeeded();
    }
  }

  @override
  void didUpdateWidget(covariant GameDiceRollView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // pending 段结果到达（判定中 → 已完成）：停轮转，起揭晓扫动
    if (!oldWidget.segment.toolCompleted && widget.segment.toolCompleted) {
      _loop.stop();
      if (widget.segment.live) {
        _startSweepIfNeeded();
      }
    }
    if (!_isRolling && _loop.isAnimating) _loop.stop();
  }

  /// 结果已出且允许动画（animate）、有可选分支 → 播一次揭晓扫动
  void _startSweepIfNeeded() {
    final seg = widget.segment;
    if (!widget.animate ||
        seg.error != null ||
        seg.selectedLabel == null ||
        seg.branches.isEmpty) {
      return;
    }
    _sweep.forward(from: 0);
  }

  void _onSweepStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      widget.onAnimated?.call();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final seg = widget.segment;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: AnimatedBuilder(
        animation: Listenable.merge([_loop, _sweep]),
        builder: (context, _) {
          final winnerIdx = _winnerIndex;
          final highlighted = _highlightIndex;
          final glow = seg.error == null && winnerIdx != null
              ? (widget.animate ? _glow.value : 1.0)
              : 0.0;

          return Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: _borderColor(theme, glow),
                width: 1.2,
              ),
              boxShadow: [
                if (glow > 0)
                  BoxShadow(
                    color: theme.colorScheme.primary
                        .withValues(alpha: 0.25 * glow),
                    blurRadius: 18 + 6 * glow,
                  ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _header(theme, glow),
                if (seg.branches.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  for (var i = 0; i < seg.branches.length; i++)
                    _branchRow(
                      theme,
                      seg.branches[i],
                      highlighted: highlighted == i,
                      isWinner: winnerIdx == i,
                      winnerScale: winnerIdx == i && widget.animate
                          ? _pop.value
                          : (winnerIdx == i ? 1.03 : 1.0),
                    ),
                ],
                if (seg.error != null) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(Icons.error_outline,
                          size: 15, color: theme.colorScheme.error),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          seg.error!,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: theme.colorScheme.error),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  // ===== 状态推导 =====

  /// 选中分支索引（未定/失败为 null）
  int? get _winnerIndex {
    final label = widget.segment.selectedLabel;
    if (label == null) return null;
    final idx = widget.segment.branches.indexWhere((b) => b.label == label);
    return idx >= 0 ? idx : null;
  }

  /// 当前被高亮的分支索引（轮转/扫动中；静态时=选中项）
  int? get _highlightIndex {
    final seg = widget.segment;
    final n = seg.branches.length;
    if (n == 0) return null;
    if (seg.error != null) return null;

    if (_isRolling) {
      return ((n * 2) * _loop.value).floor() % n;
    }
    if (_sweep.isAnimating) {
      final winner = _winnerIndex ?? 0;
      final steps = n * 3 + winner; // 落点步 ≡ winner (mod n)
      final t = Curves.easeOutCubic.transform(_sweep.value);
      return (steps * t).floor().clamp(0, steps) % n;
    }
    return _winnerIndex;
  }

  // ===== 视觉部件 =====

  Color _borderColor(ThemeData theme, double glow) {
    if (glow > 0) {
      return Color.lerp(
          theme.colorScheme.outlineVariant, theme.colorScheme.primary, glow)!;
    }
    if (_isRolling) {
      // 呼吸辉光边框
      final t = 0.5 - 0.5 * math.cos(2 * math.pi * _loop.value);
      return Color.lerp(theme.colorScheme.outlineVariant,
          theme.colorScheme.primary.withValues(alpha: 0.8), t)!;
    }
    return theme.colorScheme.outlineVariant.withValues(alpha: 0.5);
  }

  /// 头部：旋转骰子 + 标题/缘由 + 状态词
  Widget _header(ThemeData theme, double glow) {
    final seg = widget.segment;
    final angle = _diceAngle;
    final statusText = seg.error != null
        ? '判定失败'
        : _isRolling
            ? '概率判定中'
            : !seg.toolCompleted
                ? '判定未完成'
                : (widget.animate && _sweep.isAnimating ? '命运落定中…' : '命运落定');

    return Row(
      children: [
        Transform.rotate(
          angle: angle,
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  theme.colorScheme.primary.withValues(alpha: 0.85),
                  theme.colorScheme.tertiary.withValues(alpha: 0.85),
                ],
              ),
              boxShadow: [
                if (glow > 0)
                  BoxShadow(
                    color:
                        theme.colorScheme.primary.withValues(alpha: 0.4 * glow),
                    blurRadius: 10,
                  ),
              ],
            ),
            child:
                const Icon(Icons.casino_rounded, size: 19, color: Colors.white),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('概率判定', style: theme.textTheme.titleSmall),
              if (seg.reason.isNotEmpty)
                Text(
                  seg.reason,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.outline),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
            ],
          ),
        ),
        AnimatedDefaultTextStyle(
          duration: AppMotion.base + AppMotion.fast,
          style: (theme.textTheme.labelMedium ?? const TextStyle()).copyWith(
            color: glow > 0.5
                ? theme.colorScheme.primary
                : theme.colorScheme.outline,
            fontWeight: FontWeight.w600,
          ),
          child: Text(statusText),
        ),
      ],
    );
  }

  /// 骰子角度：判定中匀速自旋；揭晓中减速回正；静态归位
  double get _diceAngle {
    if (_isRolling) return _loop.value * 4 * math.pi;
    if (_sweep.isAnimating) return -4 * math.pi * (1 - _sweepEase.value);
    return 0;
  }

  /// 分支行：标签 + 百分比；扫动高亮 / 选中辉光
  Widget _branchRow(
    ThemeData theme,
    GameRollBranch branch, {
    required bool highlighted,
    required bool isWinner,
    required double winnerScale,
  }) {
    final baseColor = theme.colorScheme.onSurfaceVariant;
    final active = highlighted || isWinner;
    final Color bg;
    final Color fg;
    if (isWinner) {
      bg =
          theme.colorScheme.primary.withValues(alpha: 0.16 + 0.1 * _glow.value);
      fg = theme.colorScheme.primary;
    } else if (highlighted) {
      bg = theme.colorScheme.primary.withValues(alpha: 0.10);
      fg = theme.colorScheme.primary;
    } else {
      bg = Colors.transparent;
      fg = baseColor;
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Transform.scale(
        scale: winnerScale,
        alignment: Alignment.centerLeft,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: active
                  ? theme.colorScheme.primary.withValues(alpha: 0.55)
                  : theme.colorScheme.outlineVariant.withValues(alpha: 0.3),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  branch.label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: fg,
                    fontWeight: isWinner || highlighted
                        ? FontWeight.w700
                        : FontWeight.w500,
                  ),
                ),
              ),
              Text(
                branch.percent,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: fg,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  fontWeight: isWinner ? FontWeight.w800 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
