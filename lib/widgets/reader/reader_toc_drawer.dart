/// 阅读器目录抽屉（UI 2.0，design/ui-redesign-v4.html · 05 目录抽屉）
///
/// 左侧抽屉列全部章节：当前章高亮、已读/在读态；点击跳章。
/// 「书签 · 笔记」页签随 P2 书签表一起上，本版只做目录。
library;

import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';
import '../../core/constants/app_radius.dart';
import '../../core/constants/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/theme/reader_palette.dart';
import '../../models/chapter.dart';

/// 弹出目录抽屉；返回被选中的章（null = 直接关闭）
Future<int?> showReaderTocDrawer({
  required BuildContext context,
  required ReaderBackground palette,
  required List<Chapter> chapters,
  required int currentIndex,
}) {
  return showGeneralDialog<int>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '目录',
    barrierColor: Colors.black.withValues(alpha: 0.42),
    transitionDuration: AppMotion.layer,
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return Align(
        alignment: Alignment.centerLeft,
        child: ReaderTocDrawer(
          palette: palette,
          chapters: chapters,
          currentIndex: currentIndex,
        ),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final CurvedAnimation curved = CurvedAnimation(
        parent: animation,
        curve: AppMotion.layerEmphasized,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(-1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}

/// 目录抽屉本体
class ReaderTocDrawer extends StatelessWidget {
  final ReaderBackground palette;
  final List<Chapter> chapters;
  final int currentIndex;

  const ReaderTocDrawer({
    super.key,
    required this.palette,
    required this.chapters,
    required this.currentIndex,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: palette.bgColor,
      elevation: 0,
      child: SafeArea(
        child: Container(
          width: 300,
          decoration: BoxDecoration(
            border: Border(
              right: BorderSide(color: palette.lineColor),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 抽屉头
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, AppSpacing.sm),
                child: Row(
                  children: [
                    Text('目录',
                        style: AppTypography.head
                            .copyWith(color: palette.inkColor)),
                    const SizedBox(width: AppSpacing.sm),
                    Text('${chapters.length} 章',
                        style: AppTypography.caption
                            .copyWith(color: palette.inkDimColor)),
                  ],
                ),
              ),
              Divider(height: 1, color: palette.lineColor),
              // 章节列表
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                  itemCount: chapters.length,
                  itemBuilder: (context, index) {
                    final bool isCurrent = index == currentIndex;
                    final bool isRead = index < currentIndex;
                    return _TocRow(
                      palette: palette,
                      title: chapters[index].title,
                      index: index,
                      isCurrent: isCurrent,
                      isRead: isRead,
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TocRow extends StatelessWidget {
  final ReaderBackground palette;
  final String title;
  final int index;
  final bool isCurrent;
  final bool isRead;

  const _TocRow({
    required this.palette,
    required this.title,
    required this.index,
    required this.isCurrent,
    required this.isRead,
  });

  @override
  Widget build(BuildContext context) {
    final Color textColor = isCurrent
        ? palette.bgColor
        : isRead
            ? palette.inkDimColor
            : palette.inkColor;
    return Material(
      color: isCurrent ? palette.inkColor.withValues(alpha: 0.92) : Colors.transparent,
      child: InkWell(
        onTap: () => Navigator.of(context).pop(index),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg, vertical: 10),
          child: Row(
            children: [
              SizedBox(
                width: 30,
                child: Text(
                  '${index + 1}'.padLeft(2, '0'),
                  style: TextStyle(
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: textColor.withValues(alpha: 0.65),
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.body.copyWith(
                    fontSize: 14,
                    color: textColor,
                    fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              if (isCurrent && !isRead)
                Container(
                  margin: const EdgeInsets.only(left: 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: palette.highlightColor,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Text('在读',
                      style: TextStyle(
                          fontSize: 9.5, color: palette.inkColor)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
