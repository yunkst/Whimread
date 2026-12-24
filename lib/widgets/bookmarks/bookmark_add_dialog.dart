import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/webview_providers.dart';
import '../../services/bookmark_service.dart';
import '../common/text_prompt_dialog.dart';

// ============================================================
// 添加收藏按钮
// ============================================================

class AddBookmarkButton extends ConsumerWidget {
  final String currentUrl;

  const AddBookmarkButton({required this.currentUrl});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bookmarksAsync = ref.watch(bookmarkListProvider);
    final isBookmarked =
        bookmarksAsync.value?.any((b) => b.url == currentUrl) ?? false;
    final colorScheme = Theme.of(context).colorScheme;

    return IconButton(
      icon: Icon(
        isBookmarked ? Icons.bookmark : Icons.bookmark_add_outlined,
        size: 22,
        color: isBookmarked
            ? colorScheme.primary
            : colorScheme.onSurface.withValues(alpha: 0.6),
      ),
      tooltip: isBookmarked ? '已收藏' : '收藏当前页面',
      onPressed: isBookmarked
          ? null
          : () async {
              final uri = Uri.tryParse(currentUrl);
              final defaultTitle = uri?.host ?? currentUrl;

              final result =
                  await showDialog<({String title, String? groupId})>(
                context: context,
                builder: (ctx) => _AddBookmarkDialog(
                  defaultTitle: defaultTitle,
                  url: currentUrl,
                ),
              );

              if (result != null && result.title.isNotEmpty) {
                ref.read(bookmarkListProvider.notifier).addBookmark(
                      title: result.title,
                      url: currentUrl,
                      groupId: result.groupId,
                    );
              }
            },
    );
  }
}

/// 添加收藏对话框（支持选分组）
class _AddBookmarkDialog extends ConsumerStatefulWidget {
  final String defaultTitle;
  final String url;

  const _AddBookmarkDialog({
    required this.defaultTitle,
    required this.url,
  });

  @override
  ConsumerState<_AddBookmarkDialog> createState() => _AddBookmarkDialogState();
}

class _AddBookmarkDialogState extends ConsumerState<_AddBookmarkDialog> {
  late final TextEditingController _titleController;
  String? _selectedGroupId; // null = 未分组
  static const String _newGroupSentinel = '__new_group__';

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.defaultTitle);
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final groupsAsync = ref.watch(bookmarkGroupListProvider);
    final groups = groupsAsync.value ?? const <BookmarkGroup>[];

    return AlertDialog(
      title: const Text('添加收藏'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _titleController,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '标题',
              isDense: true,
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            initialValue: _selectedGroupId,
            isDense: true,
            decoration: const InputDecoration(
              labelText: '分组（可选）',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            items: <DropdownMenuItem<String?>>[
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('未分组'),
              ),
              ...groups.map((g) => DropdownMenuItem<String?>(
                    value: g.id,
                    child: Text(g.name, overflow: TextOverflow.ellipsis),
                  )),
              const DropdownMenuItem<String?>(
                value: _newGroupSentinel,
                child: Text('➕ 新建分组…'),
              ),
            ],
            onChanged: (value) async {
              if (value == _newGroupSentinel) {
                final name = await _showCreateGroupInline(context);
                if (name != null && name.isNotEmpty) {
                  final created = await ref
                      .read(bookmarkGroupListProvider.notifier)
                      .addGroup(name);
                  if (created != null && mounted) {
                    setState(() => _selectedGroupId = created.id);
                  }
                }
              } else {
                setState(() => _selectedGroupId = value);
              }
            },
          ),
          const SizedBox(height: 12),
          Text(
            widget.url,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).hintColor,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final title = _titleController.text.trim();
            if (title.isNotEmpty) {
              Navigator.of(context)
                  .pop((title: title, groupId: _selectedGroupId));
            }
          },
          child: const Text('添加'),
        ),
      ],
    );
  }

  Future<String?> _showCreateGroupInline(BuildContext context) {
    return TextPromptDialog.show(
      context,
      title: '新建分组',
      label: '分组名',
      initialValue: null,
      confirmText: '创建',
    );
  }
}
