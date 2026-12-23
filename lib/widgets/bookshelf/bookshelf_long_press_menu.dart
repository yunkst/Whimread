/// 书架长按菜单（UI 2.0 P3 · design/ui-redesign-v4 01 书架屏）
///
/// 居中弹层（290 宽、圆角 20），按使用频率分组：
/// 继续阅读 / 书籍详情 · 目录 · 人物 / 让 AI 伴读这本书 ‖ 设置封面 /
/// （删除封面，有封面时）/ 移出书架（danger）。
library;

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../models/novel.dart';
import '../novel/novel_cover.dart';

/// 弹出书卡长按菜单；各回调由调用方执行（弹层先行关闭）。
Future<void> showBookshelfMenu({
  required BuildContext context,
  required Novel novel,
  required double percent, // 0~1，头部副标显示
  required VoidCallback onContinue,
  required VoidCallback onOpenBookPage,
  required VoidCallback onCompanion,
  required VoidCallback onSetCover,
  required VoidCallback onEditTitle,
  required VoidCallback onRemoveCover,
  required VoidCallback onRemove,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    builder: (dialogContext) {
      final c = dialogContext.appColors;
      Widget item(
        IconData icon,
        String label,
        VoidCallback onTap, {
        bool accent = false,
        bool danger = false,
      }) {
        final Color color = danger
            ? c.error
            : accent
                ? c.accent2
                : c.ink;
        return InkWell(
          onTap: () {
            Navigator.of(dialogContext).pop();
            onTap();
          },
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Row(
              children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: color,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }

      return Center(
        child: Material(
          color: c.surface,
          borderRadius: BorderRadius.circular(20),
          elevation: 8,
          shadowColor: Colors.black38,
          child: Container(
            width: 290,
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 头部：封面 + 书名 + 作者 · 进度
                Row(
                  children: [
                    SizedBox(
                      width: 52,
                      child: AspectRatio(
                        aspectRatio: 3 / 4,
                        child: NovelCover(novel: novel, width: 52),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '《${novel.title}》',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.novelTitle.copyWith(
                                fontSize: 16, color: c.ink),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${novel.author} · ${(percent * 100).round()}%',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 11.5, color: c.inkSoft),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                item(Icons.play_circle_outline, '继续阅读', onContinue),
                item(Icons.menu_book_outlined, '书籍详情 · 目录 · 人物',
                    onOpenBookPage),
                item(Icons.auto_awesome, '让 AI 伴读这本书', onCompanion,
                    accent: true),
                Divider(height: 12, color: c.line),
                item(Icons.edit_outlined, '编辑书名', onEditTitle),
                item(Icons.image_outlined, '设置封面', onSetCover),
                if (novel.coverMediaId != null)
                  item(Icons.hide_image_outlined, '删除封面', onRemoveCover),
                item(Icons.delete_outline, '移出书架', onRemove, danger: true),
              ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
