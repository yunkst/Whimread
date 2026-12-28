import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';

/// 页签行：目录 / 人物 / 设定 / 番外 / 互动（选中 3px 琥珀下划线）
class BookPageTabBar extends StatelessWidget {
  const BookPageTabBar({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return TabBar(
      labelColor: c.ink,
      unselectedLabelColor: c.inkSoft,
      labelStyle: AppTypography.label
          .copyWith(fontSize: 15, fontWeight: FontWeight.w600),
      unselectedLabelStyle: AppTypography.label.copyWith(fontSize: 15),
      indicatorColor: c.accent2,
      indicatorWeight: 3,
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: Colors.transparent,
      tabs: const [
        Tab(text: '目录'),
        Tab(text: '人物'),
        Tab(text: '设定'),
        Tab(text: '番外'),
        Tab(text: '互动'),
      ],
    );
  }
}

/// 作品页加载错误视图
class BookPageErrorView extends StatelessWidget {
  final String errorMessage;
  final VoidCallback onRetry;

  const BookPageErrorView({
    super.key,
    required this.errorMessage,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            errorMessage,
            style: AppTypography.bodyProse.copyWith(
              fontSize: 15,
              color: context.appColors.error,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: onRetry,
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}

/// 番外模式的「返回主线」按钮
class BookPageBackToMainButton extends StatelessWidget {
  final VoidCallback onPressed;

  const BookPageBackToMainButton({
    super.key,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: const Icon(Icons.home_outlined),
      tooltip: '返回主线目录',
      onPressed: onPressed,
    );
  }
}
