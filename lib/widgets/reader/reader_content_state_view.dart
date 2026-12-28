import 'package:flutter/material.dart';

import '../../core/theme/reader_palette.dart';
import 'reader_error_view.dart';
import 'reader_page_skeleton.dart';

/// 所有阅读 surface 共用的内容状态壳。
///
/// 首次加载显示骨架；切章时保留旧正文并叠加细进度提示；错误与空内容
/// 使用同一套重试入口。滚动、分页和编辑 surface 只负责提供 [page]。
class ReaderContentStateView extends StatelessWidget {
  final bool isLoading;
  final bool hasContent;
  final String errorMessage;
  final ReaderBackground palette;
  final Widget? page;
  final VoidCallback onRetry;
  final VoidCallback onForceRefresh;

  const ReaderContentStateView({
    super.key,
    required this.isLoading,
    required this.hasContent,
    required this.errorMessage,
    required this.palette,
    required this.page,
    required this.onRetry,
    required this.onForceRefresh,
  });

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      if (page == null) return ReaderPageSkeleton(palette: palette);
      return Stack(
        children: [
          Positioned.fill(child: IgnorePointer(child: page!)),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ReaderPageSkeleton(palette: palette, inline: true),
          ),
        ],
      );
    }
    if (errorMessage.isNotEmpty) {
      return ReaderErrorView(
        errorMessage: errorMessage,
        onRetry: onRetry,
        palette: palette,
      );
    }
    if (!hasContent) {
      return ReaderErrorView(
        errorMessage: '章节内容为空，请尝试刷新或联系开发者',
        onRetry: onForceRefresh,
        palette: palette,
      );
    }
    return page ?? const SizedBox.shrink();
  }
}
