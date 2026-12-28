import 'package:flutter/material.dart';

import '../../core/providers/chapter_list_providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../models/novel.dart';
import '../novel/novel_cover.dart';

/// 作品页书头 hero：92px 封面 + 书名 + 作者/来源 tag + 章数进度 + 主按钮/AI 创作
class BookPageHero extends StatelessWidget {
  final Novel novel;
  final ChapterListState state;
  final VoidCallback onContinueReading;
  final VoidCallback onOpenAiCreate;

  const BookPageHero({
    super.key,
    required this.novel,
    required this.state,
    required this.onContinueReading,
    required this.onOpenAiCreate,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final bool isOriginal = novel.url.startsWith('custom://');
    final int total = state.chapters.length;
    // 以目录 provider 的最新进度为准（阅读返回后 reloadLastReadChapter
    // 只更新 state；此前读 novel 旧快照导致 hero 进度/按钮不更新）。
    final int lastRead = state.lastReadChapterIndex;
    final double percent = total > 0 && lastRead >= 0
        ? ((lastRead + 1) / total).clamp(0.0, 1.0)
        : 0.0;

    final String primaryLabel;
    if (lastRead < 0) {
      primaryLabel = '开始阅读';
    } else if (percent >= 1) {
      primaryLabel = '重读开头';
    } else {
      primaryLabel = '继续阅读 · 第 ${lastRead + 1} 章';
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 92,
                child: AspectRatio(
                  aspectRatio: 3 / 4,
                  child: NovelCover(
                    novel: novel,
                    width: 92,
                    isOriginal: isOriginal,
                  ),
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      novel.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.head
                          .copyWith(fontSize: 23, color: c.ink),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            novel.author,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: c.inkSoft),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 1),
                          decoration: BoxDecoration(
                            color: isOriginal ? c.accent2 : Colors.transparent,
                            borderRadius: BorderRadius.circular(999),
                            border:
                                isOriginal ? null : Border.all(color: c.line2),
                          ),
                          child: Text(
                            isOriginal ? '原创' : '站点',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: isOriginal ? c.surface : c.inkSoft,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '$total 章'
                      '${lastRead >= 0 ? ' · 读到 第 ${lastRead + 1} 章' : ''}',
                      style: TextStyle(fontSize: 12, color: c.inkSoft),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: SizedBox(
              height: 4,
              child: Stack(
                children: [
                  Container(color: c.surface3),
                  FractionallySizedBox(
                    widthFactor: percent,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient:
                            LinearGradient(colors: [c.accent2, c.agentAccent]),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text('${(percent * 100).round()}%',
                  style: TextStyle(
                      fontSize: 11,
                      color: c.inkSoft,
                      fontFeatures: const [FontFeature.tabularFigures()])),
              const Spacer(),
              Text('已缓存 ${state.cachedCount} / $total 章',
                  style: TextStyle(fontSize: 11, color: c.inkSoft)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Material(
                  color: c.ink,
                  borderRadius: BorderRadius.circular(999),
                  child: InkWell(
                    onTap: onContinueReading,
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 44),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                      alignment: Alignment.center,
                      child: Text(
                        primaryLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: c.surface),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Material(
                color: c.accent2.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(999),
                child: InkWell(
                  onTap: onOpenAiCreate,
                  customBorder: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 11),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.auto_awesome,
                            size: 15, color: c.agentAccent),
                        const SizedBox(width: 6),
                        Text('AI 创作',
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: c.agentAccent)),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
        ],
      ),
    );
  }
}
