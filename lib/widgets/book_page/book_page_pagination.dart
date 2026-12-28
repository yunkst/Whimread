import 'package:flutter/material.dart';

import '../../core/providers/chapter_list_providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';

/// 作品页目录分页控件。
class BookPagePagination extends StatelessWidget {
  final ChapterListState state;
  final ChapterListLogic notifier;

  const BookPagePagination({
    super.key,
    required this.state,
    required this.notifier,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final colorScheme = Theme.of(context).colorScheme;

    final isFirstPage = state.currentPage <= 1;
    final isLastPage = state.currentPage >= state.totalPages;

    // 次级按钮（首页 / 末页）：小图标 + 浅色
    Widget buildSecondaryButton({
      required IconData icon,
      required VoidCallback? onPressed,
      required String tooltip,
    }) {
      return IconButton(
        icon: Icon(icon, size: 20),
        onPressed: onPressed,
        tooltip: tooltip,
        constraints: const BoxConstraints(minHeight: 36, minWidth: 36),
        padding: EdgeInsets.zero,
        color: colorScheme.onSurfaceVariant,
        disabledColor: colorScheme.onSurfaceVariant.withValues(alpha: 0.3),
      );
    }

    // 主按钮（上一页 / 下一页）：圆形琥珀色背景
    Widget buildPrimaryButton({
      required IconData icon,
      required VoidCallback? onPressed,
      required String tooltip,
    }) {
      final enabled = onPressed != null;
      return Tooltip(
        message: tooltip,
        child: Material(
          color: enabled
              ? colors.agentAccent
              : colors.agentAccent.withValues(alpha: 0.3),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: SizedBox(
              height: 36,
              width: 36,
              child: Icon(
                icon,
                size: 22,
                color: colors.agentOnBrand,
              ),
            ),
          ),
        ),
      );
    }

    return Card(
      elevation: 1,
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
      ),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // 首页按钮
            buildSecondaryButton(
              icon: Icons.first_page,
              onPressed: isFirstPage ? null : () => notifier.goToPage(1),
              tooltip: '首页',
            ),
            const SizedBox(width: 4),
            // 上一页按钮（主按钮）
            buildPrimaryButton(
              icon: Icons.chevron_left,
              onPressed: isFirstPage
                  ? null
                  : () => notifier.goToPage(state.currentPage - 1),
              tooltip: '上一页',
            ),
            // 页码显示
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                '第 ${state.currentPage} / ${state.totalPages} 页',
                style: AppTypography.metaItalic.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            // 下一页按钮（主按钮）
            buildPrimaryButton(
              icon: Icons.chevron_right,
              onPressed: isLastPage
                  ? null
                  : () => notifier.goToPage(state.currentPage + 1),
              tooltip: '下一页',
            ),
            const SizedBox(width: 4),
            // 末页按钮
            buildSecondaryButton(
              icon: Icons.last_page,
              onPressed:
                  isLastPage ? null : () => notifier.goToPage(state.totalPages),
              tooltip: '末页',
            ),
          ],
        ),
      ),
    );
  }
}
