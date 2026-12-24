import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// 作品页「番外」页签。
class BookPageSideStoriesTab extends StatelessWidget {
  final bool isOriginal;
  final VoidCallback onOpenSideStories;

  const BookPageSideStoriesTab({
    super.key,
    required this.isOriginal,
    required this.onOpenSideStories,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.auto_stories_rounded, size: 36, color: c.inkSoft),
          const SizedBox(height: 10),
          Text(isOriginal ? '沿着原作时间线，写一个支线故事' : '还没有番外',
              style: TextStyle(fontSize: 14, color: c.ink)),
          const SizedBox(height: 4),
          Text(
            isOriginal
                ? '选定一章作为锚点，让 AI 展开番外。'
                : '选定一章作为锚点，让 AI 沿着原作的时间线写一个支线故事。',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: c.inkSoft),
          ),
          const SizedBox(height: 14),
          Material(
            color: c.accent2.withValues(alpha: 0.13),
            borderRadius: BorderRadius.circular(999),
            child: InkWell(
              onTap: onOpenSideStories,
              borderRadius: BorderRadius.circular(999),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Text('番外列表',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: c.agentAccent)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
