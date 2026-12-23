/// 书架列表行（UI 2.0 P3 · design/ui-redesign-v4 01 书架屏 .bkrow）
///
/// 46px 封面 + 书名/作者·来源 + 进度行（2px 发丝条 + 「读到 第 N 章 · x%」）
/// + 行尾 ⋯（直达作品页）。点行 = 直接阅读；长按 = 长按菜单。
library;

import 'package:flutter/material.dart';

import '../../models/novel.dart';
import '../../utils/shelf_filter.dart';
import '../novel/novel_cover.dart';

class ShelfListRow extends StatelessWidget {
  final Novel novel;
  final int totalChapters;

  /// 来源显示名（站点书；原创显示「原创」）
  final String sourceLabel;

  final VoidCallback onTap;
  final VoidCallback onMenu;
  final VoidCallback onOpenBookPage;

  const ShelfListRow({
    super.key,
    required this.novel,
    required this.totalChapters,
    required this.sourceLabel,
    required this.onTap,
    required this.onMenu,
    required this.onOpenBookPage,
  });

  double get _percent => readPercent(novel, totalChapters);

  String get _progressText {
    if (!hasReadingRecord(novel)) return '未开始';
    if (_percent >= 1) return '已读完';
    return '读到 第 ${(novel.lastReadChapterIndex ?? 0) + 1} 章 · '
        '${(_percent * 100).round()}%';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final bool hasRecord = hasReadingRecord(novel);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onMenu,
        child: Container(
          padding: const EdgeInsets.fromLTRB(0, 9, 0, 9),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: c.onSurface.withValues(alpha: 0.08)),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 46,
                child: AspectRatio(
                  aspectRatio: 3 / 4,
                  child: NovelCover(
                    novel: novel,
                    width: 46,
                    isReading: hasRecord,
                    isOriginal: novel.url.startsWith('custom://'),
                  ),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      novel.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: c.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${novel.author} · $sourceLabel',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(1),
                            child: SizedBox(
                              height: 2,
                              child: Stack(
                                children: [
                                  Container(
                                      color: c.onSurface
                                          .withValues(alpha: 0.10)),
                                  FractionallySizedBox(
                                    widthFactor:
                                        _percent.clamp(0.0, 1.0),
                                    child: Container(
                                        color: c.primary
                                            .withValues(alpha: 0.85)),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _progressText,
                          style: TextStyle(
                            fontSize: 11,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              // 行尾 ⋯ 直达作品页
              IconButton(
                icon: Icon(Icons.more_horiz, size: 20,
                    color: c.onSurfaceVariant),
                onPressed: onOpenBookPage,
                tooltip: '作品详情',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
