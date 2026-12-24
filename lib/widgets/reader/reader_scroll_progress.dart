import 'package:flutter/material.dart';

/// 滚动阅读模式的发丝进度线。只监听现有 ScrollController，不引入额外状态框架。
class ReaderScrollProgress extends StatelessWidget {
  final ScrollController controller;
  final Color color;
  final Color trackColor;

  const ReaderScrollProgress({
    super.key,
    required this.controller,
    required this.color,
    required this.trackColor,
  });

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          double progress = 0;
          if (controller.hasClients) {
            final position = controller.position;
            final extent =
                position.hasContentDimensions ? position.maxScrollExtent : 0.0;
            if (extent > 0 && position.hasPixels && position.pixels.isFinite) {
              progress = (position.pixels / extent).clamp(0.0, 1.0);
            }
          }
          return Semantics(
            label: '本章阅读进度',
            value: '${(progress * 100).round()}%',
            child: SizedBox(
              height: 3,
              child: Stack(
                children: [
                  Positioned.fill(child: ColoredBox(color: trackColor)),
                  FractionallySizedBox(
                    widthFactor: progress,
                    child: ColoredBox(color: color),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
