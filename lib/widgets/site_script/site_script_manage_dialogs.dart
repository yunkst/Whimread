import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/webview_providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../models/site_script.dart';

/// 改名对话框：编辑站点显示名（书架 Tab 优先展示；清空则回退域名）
void showSiteScriptRenameDialog(
    BuildContext context, WidgetRef ref, SiteScript script) {
  final controller = TextEditingController(text: script.displayName);
  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('重命名站点'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '域名: ${script.domain}',
            style: AppTypography.novelTitle.copyWith(
              fontSize: 14,
              color: context.appColors.ink,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: controller,
            maxLength: 50,
            decoration: const InputDecoration(
              labelText: '站点显示名',
              hintText: '书架 Tab 显示的名字',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            style: const TextStyle(fontSize: 14),
            autofocus: true,
          ),
          const SizedBox(height: 8),
          Text(
            '留空则显示域名。此名字也会显示在书架的站点 Tab 上。',
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () async {
            final displayName = controller.text.trim();
            Navigator.pop(ctx);
            try {
              await ref
                  .read(siteScriptListProvider.notifier)
                  .renameScript(script.id, displayName);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('站点名称已保存')),
                );
              }
            } catch (e) {
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('保存站点名称失败: $e')),
              );
            }
          },
          child: const Text('保存'),
        ),
      ],
    ),
  ).whenComplete(controller.dispose);
}

/// 删除确认对话框
void showSiteScriptDeleteConfirm(
    BuildContext context, WidgetRef ref, SiteScript script) {
  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('删除脚本'),
      content: Text(
        '确定要删除 ${script.domain} 的提取脚本吗？\n\n'
        '此操作不可撤销。',
        style: const TextStyle(fontSize: 14),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
        FilledButton(
          style:
              FilledButton.styleFrom(backgroundColor: context.appColors.error),
          onPressed: () async {
            Navigator.pop(ctx);
            try {
              await ref
                  .read(siteScriptListProvider.notifier)
                  .deleteScript(script.id);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('脚本已删除')),
                );
              }
            } catch (e) {
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('删除脚本失败: $e')),
              );
            }
          },
          child: const Text('删除'),
        ),
      ],
    ),
  );
}
