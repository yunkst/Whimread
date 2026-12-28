import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/webview_providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../models/site_script.dart';
import 'site_script_card_widgets.dart';
import 'site_script_detail_dialog.dart';
import 'site_script_manage_dialogs.dart';
import 'site_script_verify_flow.dart';

/// 单个脚本卡片
class SiteScriptCard extends ConsumerWidget {
  final SiteScript script;

  const SiteScriptCard({super.key, required this.script});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final appColors = context.appColors;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 域名行
          Row(
            children: [
              Icon(Icons.language, size: 16, color: colorScheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  script.displayName.isNotEmpty
                      ? script.displayName
                      : script.domain,
                  style: AppTypography.novelTitle.copyWith(
                    fontSize: 14,
                    color: colorScheme.onSurface,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (script.isVerified)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: appColors.successContainer,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '已验证',
                    style: TextStyle(
                      fontSize: 12,
                      color: appColors.onSuccessContainer,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          // 显示名（与域名不同时展示，便于了解书架 Tab 名称来源）
          if (script.displayName.isNotEmpty &&
              script.displayName != script.domain)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                '站点：${script.domain}',
                style: AppTypography.metaItalic.copyWith(
                  fontSize: 11,
                  color: context.appColors.inkSoft,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          // 脚本槽位状态 + 来源标签
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              SiteScriptChip(
                label: '目录脚本',
                hasScript: script.hasChapterListJs,
              ),
              SiteScriptChip(
                label: '内容脚本',
                hasScript: script.hasChapterContentJs,
              ),
              if (!script.isEnabled)
                SiteScriptChip(
                  label: '已停用',
                  hasScript: false,
                  color: context.appColors.error,
                ),
            ],
          ),
          const SizedBox(height: 4),
          // 使用统计
          Text(
            '使用 ${script.useCount} 次 · ${_formatDate(script.createdAtDateTime)}',
            style: AppTypography.metaItalic.copyWith(
              fontSize: 11,
              color: context.appColors.inkSoft,
            ),
          ),
          const SizedBox(height: 8),
          // 操作按钮
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 4,
            runSpacing: 4,
            children: [
              SiteScriptActionButton(
                icon: Icons.visibility_outlined,
                label: '查看',
                onTap: () => showDialog(
                  context: context,
                  builder: (ctx) => SiteScriptDetailDialog(script: script),
                ),
              ),
              SiteScriptActionButton(
                icon: Icons.edit_outlined,
                label: '改名',
                onTap: () => showSiteScriptRenameDialog(context, ref, script),
              ),
              SiteScriptActionButton(
                icon: Icons.check_circle_outline,
                label: '验证',
                onTap: () => showSiteScriptVerifyConfirm(context, ref, script),
              ),
              SiteScriptActionButton(
                icon: script.isEnabled
                    ? Icons.toggle_on_outlined
                    : Icons.toggle_off_outlined,
                label: script.isEnabled ? '停用' : '启用',
                onTap: () async {
                  try {
                    await ref
                        .read(siteScriptListProvider.notifier)
                        .setScriptEnabled(script.id, !script.isEnabled);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(script.isEnabled ? '已停用脚本' : '已启用脚本'),
                          duration: const Duration(seconds: 1),
                        ),
                      );
                    }
                  } catch (e) {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('设置脚本启停失败: $e')),
                    );
                  }
                },
              ),
              SiteScriptActionButton(
                icon: Icons.delete_outline,
                label: '删除',
                color: appColors.error,
                onTap: () => showSiteScriptDeleteConfirm(context, ref, script),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }
}
