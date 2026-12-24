import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';
import '../../screens/media_preview_screen.dart';
import '../../screens/text_game/game_transcript_projector.dart';
import '../media/media_view.dart';

/// 场景插图段
///
/// 渲染直接读消息链里的 tool result（生图同步完成，结果即最终态）；
/// 未完成 → shimmer 流光占位；出图 → 淡入+缩放登场（AnimatedSwitcher，
/// 按 mediaIds 记账，同图重建不重播）；失败 → 错误文案。
class GameSceneImageView extends StatefulWidget {
  final GameSceneImage segment;

  const GameSceneImageView({super.key, required this.segment});

  @override
  State<GameSceneImageView> createState() => _GameSceneImageViewState();
}

class _GameSceneImageViewState extends State<GameSceneImageView>
    with SingleTickerProviderStateMixin {
  /// 占位 shimmer 循环（仅在等待出图期间运转）
  late final AnimationController _shimmer = AnimationController(
    vsync: this,
    duration: AppMotion.layer * 4 + AppMotion.base * 2,
  );

  @override
  void initState() {
    super.initState();
    _syncShimmer();
  }

  @override
  void didUpdateWidget(covariant GameSceneImageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncShimmer();
  }

  /// 占位中才转循环；出图/失败即停（不空转耗电）
  void _syncShimmer() {
    final need = !widget.segment.toolCompleted;
    if (need && !_shimmer.isAnimating) {
      _shimmer.repeat();
    } else if (!need && _shimmer.isAnimating) {
      _shimmer.stop();
    }
  }

  @override
  void dispose() {
    _shimmer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (!widget.segment.toolCompleted) {
      child = _shimmerBox(context);
    } else {
      final mediaIds = parseSceneImageMediaIds(widget.segment.toolResultJson);
      if (mediaIds.isNotEmpty) {
        child = _mediaList(context, mediaIds);
      } else {
        final error = parseSceneImageError(widget.segment.toolResultJson);
        child = _statusBox(
          context,
          Icons.history_toggle_off,
          error ?? '本次运行未完成生成，图片不可用',
        );
      }
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: child,
    );
  }

  Widget _mediaList(BuildContext context, List<String> mediaIds) {
    if (mediaIds.isEmpty) {
      return _statusBox(context, Icons.image_not_supported_outlined, '图片不可用');
    }
    // MediaView 非全屏分支内部 Stack(fit: expand)，必须 bounded 约束；
    // AnimatedSwitcher 按 mediaId 记账：占位 → 出图播一次登场，重建不重播
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: AspectRatio(
        aspectRatio: 4 / 3,
        child: AnimatedSwitcher(
          duration: AppMotion.layer + AppMotion.fast,
          switchInCurve: Curves.easeOutCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.96, end: 1).animate(animation),
              child: child,
            ),
          ),
          child: MediaView(
            key: ValueKey('scene_img_${mediaIds.first}'),
            mediaId: mediaIds.first,
            onTap: () => MediaPreviewScreen.open(context, mediaIds.first),
          ),
        ),
      ),
    );
  }

  /// 生成中占位：shimmer 流光扫过 + 转圈 + 文案
  Widget _shimmerBox(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedBuilder(
      animation: _shimmer,
      builder: (context, _) {
        final t = _shimmer.value;
        return Container(
          height: 160,
          width: double.infinity,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            gradient: LinearGradient(
              begin: Alignment(-1 + 2 * t - 0.6, 0),
              end: Alignment(-1 + 2 * t + 0.6, 0),
              colors: [
                theme.colorScheme.surfaceContainerHighest,
                theme.colorScheme.surfaceContainerHighest
                    .withValues(alpha: 0.5),
                theme.colorScheme.surfaceContainerHighest,
              ],
            ),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '插图生成中…',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.outline),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 2,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _statusBox(
    BuildContext context,
    IconData? icon,
    String message, {
    bool spinner = false,
  }) {
    final theme = Theme.of(context);
    return Container(
      height: 160,
      width: double.infinity,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.center,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (spinner)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else if (icon != null)
            Icon(icon, size: 18, color: theme.colorScheme.outline),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              message,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.outline),
              overflow: TextOverflow.ellipsis,
              maxLines: 2,
            ),
          ),
        ],
      ),
    );
  }
}
