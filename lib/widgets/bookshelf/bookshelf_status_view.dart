import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';

/// 冷启动/刷新骨架，避免把「尚未加载」误显示成空书架。
class BookshelfLoadingView extends StatelessWidget {
  const BookshelfLoadingView({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return RepaintBoundary(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
        children: [
          Text('书架', style: AppTypography.display.copyWith(color: c.ink)),
          const SizedBox(height: 18),
          const SizedBox(height: 44, child: _SkeletonBox()),
          const SizedBox(height: 24),
          const Row(
            children: [
              Expanded(child: SizedBox(height: 120, child: _SkeletonBox())),
            ],
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              for (var i = 0; i < 3; i++) ...[
                const Expanded(
                    child: SizedBox(height: 220, child: _SkeletonBox())),
                if (i < 2) const SizedBox(width: 14),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// 书架加载失败与重试入口。
class BookshelfLoadErrorView extends StatelessWidget {
  final Object error;
  final VoidCallback onRetry;

  const BookshelfLoadErrorView({
    super.key,
    required this.error,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_outlined, size: 48, color: c.inkSoft),
            const SizedBox(height: 12),
            Text('书架加载失败', style: AppTypography.head.copyWith(color: c.ink)),
            const SizedBox(height: 8),
            Text(
              '请检查本地数据后重试。\n$error',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: c.inkSoft),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 书架空态（图标 + 标题 + 说明）。
class BookshelfEmptyView extends StatelessWidget {
  final String title;
  final String subtitle;

  const BookshelfEmptyView({
    super.key,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(26),
              border: Border.all(color: c.line),
            ),
            alignment: Alignment.center,
            child:
                Icon(Icons.menu_book_outlined, size: 38, color: c.agentAccent),
          ),
          const SizedBox(height: 14),
          Text(title, style: AppTypography.head.copyWith(color: c.ink)),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: TextStyle(fontSize: 12.5, color: c.inkSoft),
          ),
        ],
      ),
    );
  }
}

/// 轻量骨架块（不播放动画，避免冷启动时持续重绘整个书架）。
class _SkeletonBox extends StatelessWidget {
  const _SkeletonBox();

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
      ),
    );
  }
}
