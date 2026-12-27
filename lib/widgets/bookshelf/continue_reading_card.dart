/// 书架续读卡（UI 2.0 P3 · design/ui-redesign-v4 01 书架屏 hero-card）
///
/// 最近阅读一本的封面探出卡：眉行「正在读 · 第 N 章 {章名}」+ 衬线书名 +
/// 上次读到的句子 + 3px 渐变进度条 + 百分比/章数 + 继续阅读/书籍详情。
/// 整卡点击即读。封面探出卡片顶部（设计稿 .hc-cover margin-top -42px）。
library;

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../models/novel.dart';
import '../novel/novel_cover.dart';

/// 续读卡数据视图模型（由 continueReadingInfoProvider 装配）
class ContinueReadingCardData {
  final Novel novel;

  /// 上次阅读的章（0 基）
  final int chapterIndex;

  /// 章节名（去「第 N 章」前缀）
  final String chapterName;

  /// 上次读到的句子（无锚点时为空）
  final String lastLine;

  /// 阅读进度 0~1（章节口径）
  final double percent;
  final int totalChapters;

  const ContinueReadingCardData({
    required this.novel,
    required this.chapterIndex,
    required this.chapterName,
    required this.lastLine,
    required this.percent,
    required this.totalChapters,
  });
}

class ContinueReadingCard extends StatelessWidget {
  final ContinueReadingCardData data;
  final VoidCallback onRead;
  final VoidCallback onOpenBookPage;

  const ContinueReadingCard({
    super.key,
    required this.data,
    required this.onRead,
    required this.onOpenBookPage,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final novel = data.novel;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 46, 16, 4),
      child: Material(
        color: c.surface,
        borderRadius: BorderRadius.circular(20),
        elevation: 2,
        shadowColor: Colors.black26,
        child: InkWell(
          onTap: onRead,
          borderRadius: BorderRadius.circular(20),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final textScale = MediaQuery.textScalerOf(context).scale(13);
                final compact = constraints.maxWidth < 260 || textScale > 18;
                final coverWidth = compact ? 64.0 : 82.0;
                final primaryButton =
                    _pill(label: '继续阅读', primary: true, onTap: onRead, c: c);
                final detailButton = _pill(
                    label: '书籍详情', primary: false, onTap: onOpenBookPage, c: c);

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Transform.translate(
                      offset: const Offset(0, -38),
                      child: SizedBox(
                        width: coverWidth,
                        child: AspectRatio(
                          aspectRatio: 3 / 4,
                          child: NovelCover(
                            novel: novel,
                            width: coverWidth,
                            isReading: true,
                            isOriginal: novel.url.startsWith('custom://'),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildEyebrow(c),
                          const SizedBox(height: 4),
                          Text(
                            novel.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.novelTitle.copyWith(
                              fontSize: 19,
                              color: c.ink,
                            ),
                          ),
                          if (data.lastLine.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              '"${data.lastLine}"',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    fontSize: 12.5,
                                    height: 1.6,
                                    color: c.inkSoft,
                                  ),
                            ),
                          ],
                          const SizedBox(height: 10),
                          _buildProgress(c),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Text(
                                '${(data.percent * 100).round()}%',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: c.inkSoft,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  '共 ${data.totalChapters} 章',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.right,
                                  style:
                                      TextStyle(fontSize: 11, color: c.inkSoft),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (compact)
                            Column(
                              children: [
                                SizedBox(
                                    width: double.infinity,
                                    child: primaryButton),
                                const SizedBox(height: 8),
                                SizedBox(
                                    width: double.infinity,
                                    child: detailButton),
                              ],
                            )
                          else
                            Row(
                              children: [
                                Expanded(child: primaryButton),
                                const SizedBox(width: 10),
                                Expanded(child: detailButton),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// 眉行：琥珀圆点 + 「正在读 · 第 N 章 {章名}」
  Widget _buildEyebrow(AppColors c) {
    return Row(
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: c.accent2,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: c.accent2.withValues(alpha: 0.25),
                blurRadius: 4,
                spreadRadius: 2,
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            '正在读 · 第 ${data.chapterIndex + 1} 章'
            '${data.chapterName.isEmpty ? '' : ' ${data.chapterName}'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.7,
              color: c.agentAccent,
            ),
          ),
        ),
      ],
    );
  }

  /// 3px 渐变进度条
  Widget _buildProgress(AppColors c) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: SizedBox(
        height: 3,
        child: Stack(
          children: [
            Container(color: c.surface3),
            FractionallySizedBox(
              widthFactor: data.percent.clamp(0.0, 1.0),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [c.accent2, c.agentAccent]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pill({
    required String label,
    required bool primary,
    required VoidCallback onTap,
    required AppColors c,
  }) {
    return Material(
      color: primary ? c.ink : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: primary ? BorderSide.none : BorderSide(color: c.line2),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
        ),
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: primary ? c.surface : c.ink2,
            ),
          ),
        ),
      ),
    );
  }
}
