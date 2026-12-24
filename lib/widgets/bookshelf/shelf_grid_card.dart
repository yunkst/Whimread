/// 书架网格卡（UI 2.0 P3 · design/ui-redesign-v4 01 书架屏 .bk）
///
/// 3:4 封面卡 + 衬线标题（2 行）+ 作者 + 2px 发丝进度。
/// 点按 = 直接阅读；右上角 ⋯ / 长按 = 长按菜单。
library;

import 'package:flutter/material.dart';

import '../../models/novel.dart';
import '../novel/novel_cover.dart';
import '../../utils/shelf_filter.dart';

class ShelfGridCard extends StatelessWidget {
  final Novel novel;
  final int totalChapters;
  final VoidCallback onTap;
  final VoidCallback onMenu;

  const ShelfGridCard({
    super.key,
    required this.novel,
    required this.totalChapters,
    required this.onTap,
    required this.onMenu,
  });

  double get _percent => readPercent(novel, totalChapters);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final bool hasRecord = hasReadingRecord(novel);

    return RepaintBoundary(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: onMenu,
          borderRadius: BorderRadius.circular(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 3 / 4,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    NovelCover(
                      novel: novel,
                      isReading: hasRecord,
                      isOriginal: novel.url.startsWith('custom://'),
                    ),
                    // 可见菜单入口；IconButton 保持 48dp 触控区域，长按仍可用。
                    Positioned(
                      top: 0,
                      right: 0,
                      child: IconButton(
                        onPressed: onMenu,
                        tooltip: '书籍菜单',
                        icon: Icon(Icons.more_horiz,
                            size: 20, color: c.onSurface),
                        style: IconButton.styleFrom(
                          backgroundColor: c.surface.withValues(alpha: 0.86),
                          minimumSize: const Size(48, 48),
                          padding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(
                novel.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                  color: c.onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                novel.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: c.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              // 2px 发丝进度
              ClipRRect(
                borderRadius: BorderRadius.circular(1),
                child: SizedBox(
                  height: 2,
                  child: Stack(
                    children: [
                      Container(color: c.onSurface.withValues(alpha: 0.10)),
                      FractionallySizedBox(
                        widthFactor: _percent.clamp(0.0, 1.0),
                        child:
                            Container(color: c.primary.withValues(alpha: 0.85)),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
