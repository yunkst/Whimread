import 'package:flutter/material.dart';

import '../../core/theme/reader_palette.dart';

/// 分页切章时的轻量骨架：保留旧页时仅显示顶部进度提示，首次加载用文本行占位。
class ReaderPageSkeleton extends StatelessWidget {
  final ReaderBackground palette;
  final bool inline;

  const ReaderPageSkeleton({
    super.key,
    required this.palette,
    this.inline = false,
  });

  @override
  Widget build(BuildContext context) {
    if (inline) {
      return ColoredBox(
        color: palette.bgColor,
        child: LinearProgressIndicator(
          minHeight: 2,
          backgroundColor: palette.lineColor,
          valueColor: AlwaysStoppedAnimation<Color>(
            palette.inkColor.withValues(alpha: 0.45),
          ),
        ),
      );
    }

    return ColoredBox(
      color: palette.bgColor,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 72, 24, 64),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final width in [0.92, 0.98, 0.86, 0.94, 0.72])
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: FractionallySizedBox(
                  widthFactor: width,
                  child: Container(
                    height: 12,
                    decoration: BoxDecoration(
                      color: palette.inkColor.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ),
              ),
            const Spacer(),
            const LinearProgressIndicator(minHeight: 2),
          ],
        ),
      ),
    );
  }
}
