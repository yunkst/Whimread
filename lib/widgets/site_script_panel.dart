/// 站点脚本管理面板
///
/// 以 BottomSheet 形式展示所有已保存的提取脚本，
/// 支持查看详情、验证和删除操作。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/providers/webview_providers.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import 'common/bottom_sheet_header.dart';
import 'empty_states/empty_state_view.dart';
import 'site_script/site_script_card.dart';

/// 脚本管理面板（通过 showModalBottomSheet 弹出）
class SiteScriptPanel extends ConsumerWidget {
  const SiteScriptPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scriptsAsync = ref.watch(siteScriptListProvider);

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.6,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          BottomSheetHeader(
            icon: Icons.code,
            title: '脚本管理',
            titleStyle: AppTypography.novelTitle.copyWith(
              fontSize: 16,
              color: Theme.of(context).colorScheme.onSurface,
            ),
            trailing: Text(
              '${scriptsAsync.valueOrNull?.length ?? 0} 个站点',
              style: AppTypography.metaItalic.copyWith(
                color: context.appColors.inkSoft,
              ),
            ),
          ),
          // 列表区域
          Flexible(
            child: scriptsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.error_outline,
                        size: 40, color: context.appColors.error),
                    const SizedBox(height: 8),
                    Text('加载失败: $error'),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () =>
                          ref.read(siteScriptListProvider.notifier).refresh(),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
              data: (scripts) {
                if (scripts.isEmpty) {
                  return _buildEmptyState(context);
                }
                return ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: scripts.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    return SiteScriptCard(script: scripts[index]);
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return const EmptyStateView(
      icon: Icons.code_off,
      title: '暂无提取脚本',
      subtitle: 'AI 生成脚本后会自动出现在这里',
    );
  }
}
