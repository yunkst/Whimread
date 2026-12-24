import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/webview_providers.dart';
import '../../core/theme/app_typography.dart';
import '../common/text_prompt_dialog.dart';

// ============================================================
// 分组管理面板
// ============================================================

class BookmarkGroupManagementSheet extends ConsumerWidget {
  const BookmarkGroupManagementSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groupsAsync = ref.watch(bookmarkGroupListProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.6,
      ),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 顶部把手
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: colorScheme.onSurface.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                Icon(Icons.folder_open, size: 20, color: colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  '管理分组',
                  style: AppTypography.novelTitle.copyWith(
                    fontSize: 16,
                    color: colorScheme.onSurface,
                  ),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: () async {
                    final name = await _showInlineCreate(context);
                    if (name != null && name.isNotEmpty) {
                      await ref
                          .read(bookmarkGroupListProvider.notifier)
                          .addGroup(name);
                    }
                  },
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('新建'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const Divider(height: 1),
          Flexible(
            child: groupsAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (e, _) => Padding(
                padding: const EdgeInsets.all(24),
                child: Center(
                  child:
                      Text('加载失败', style: TextStyle(color: colorScheme.error)),
                ),
              ),
              data: (groups) {
                if (groups.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.all(32),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.folder_off_outlined,
                              size: 48,
                              color:
                                  colorScheme.onSurface.withValues(alpha: 0.3)),
                          const SizedBox(height: 12),
                          Text(
                            '暂无分组',
                            style: TextStyle(
                              color:
                                  colorScheme.onSurface.withValues(alpha: 0.5),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '点击右上角「新建」',
                            style: TextStyle(
                              fontSize: 12,
                              color:
                                  colorScheme.onSurface.withValues(alpha: 0.4),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return ListView.separated(
                  shrinkWrap: true,
                  itemCount: groups.length,
                  separatorBuilder: (_, __) =>
                      const Divider(height: 1, indent: 56),
                  itemBuilder: (context, index) {
                    final g = groups[index];
                    return ListTile(
                      dense: true,
                      leading: Icon(Icons.folder_outlined,
                          color: colorScheme.primary),
                      title: Text(g.name,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: Wrap(
                        spacing: 0,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            tooltip: '重命名',
                            onPressed: () async {
                              final name =
                                  await _showInlineRename(context, g.name);
                              if (name != null && name.isNotEmpty) {
                                await ref
                                    .read(bookmarkGroupListProvider.notifier)
                                    .renameGroup(g.id, name);
                              }
                            },
                          ),
                          IconButton(
                            icon: Icon(Icons.delete_outline,
                                size: 18, color: colorScheme.error),
                            tooltip: '删除',
                            onPressed: () async {
                              final confirmed = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: const Text('删除分组'),
                                  content:
                                      Text('确定删除「${g.name}」吗？\n组内收藏将归入「未分组」。'),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(ctx, false),
                                      child: const Text('取消'),
                                    ),
                                    TextButton(
                                      onPressed: () => Navigator.pop(ctx, true),
                                      child: const Text('删除'),
                                    ),
                                  ],
                                ),
                              );
                              if (confirmed == true) {
                                await ref
                                    .read(bookmarkGroupListProvider.notifier)
                                    .deleteGroup(g.id);
                              }
                            },
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Future<String?> _showInlineCreate(BuildContext context) {
    return TextPromptDialog.show(
      context,
      title: '新建分组',
      label: '分组名',
      initialValue: null,
      confirmText: '创建',
    );
  }

  Future<String?> _showInlineRename(BuildContext context, String current) {
    return TextPromptDialog.show(
      context,
      title: '重命名分组',
      label: '分组名',
      initialValue: current,
      confirmText: '保存',
    );
  }
}
