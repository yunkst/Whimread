import 'package:flutter/material.dart';

import '../../core/theme/reader_palette.dart';

/// ReaderErrorView - 阅读器错误视图
///
/// 职责：
/// - 显示错误消息
/// - 提供重试按钮
class ReaderErrorView extends StatelessWidget {
  final String errorMessage;
  final VoidCallback onRetry;
  final ReaderBackground? palette;

  const ReaderErrorView({
    super.key,
    required this.errorMessage,
    required this.onRetry,
    this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            errorMessage,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: palette?.inkColor ?? Theme.of(context).colorScheme.error,
            ),
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: onRetry,
            style: palette == null
                ? null
                : ElevatedButton.styleFrom(
                    backgroundColor: palette!.highlightColor,
                    foregroundColor: palette!.bgColor,
                  ),
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}
