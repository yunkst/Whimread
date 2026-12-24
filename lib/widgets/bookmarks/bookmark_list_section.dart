import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../services/bookmark_service.dart';
import '../common/text_prompt_dialog.dart';

/// 「未分组」在移动对话框返回值中的 sentinel（与 null 区分开，
/// null 表示用户取消，sentinel 表示用户主动选了「未分组」）。
const String moveToUngroupedSentinel = '__move_to_ungrouped__';

// ============================================================
// 收藏列表分组区块
// ============================================================

class BookmarkSection {
  final String id;
  final String name;
  final List<Bookmark> bookmarks;

  const BookmarkSection({
    required this.id,
    required this.name,
    required this.bookmarks,
  });
}

class BookmarkSectionTile extends StatelessWidget {
  final BookmarkSection section;
  final bool isExpanded;
  final VoidCallback onTapHeader;
  final void Function(Bookmark) onTapBookmark;
  final void Function(String id) onDeleteBookmark;
  final void Function(String id, String title) onRenameBookmark;
  final void Function(String id, String? groupId) onMoveBookmark;
  final void Function(String id, String name) onRenameGroup;
  final void Function(String id) onDeleteGroup;
  final List<BookmarkGroup> allGroups;
  final String ungroupedSectionId;

  const BookmarkSectionTile({
    required this.section,
    required this.isExpanded,
    required this.onTapHeader,
    required this.onTapBookmark,
    required this.onDeleteBookmark,
    required this.onRenameBookmark,
    required this.onMoveBookmark,
    required this.onRenameGroup,
    required this.onDeleteGroup,
    required this.allGroups,
    required this.ungroupedSectionId,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isUngrouped = section.id == ungroupedSectionId;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: isExpanded,
          label: '${isExpanded ? '收起' : '展开'}分组 ${section.name}，'
              '${section.bookmarks.length} 条收藏',
          onTap: onTapHeader,
          excludeSemantics: true,
          child: InkWell(
            onTap: onTapHeader,
            onLongPress:
                isUngrouped ? null : () => _showGroupHeaderMenu(context),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(
                  children: [
                    Icon(
                      isUngrouped
                          ? Icons.inbox_outlined
                          : (isExpanded
                              ? Icons.keyboard_arrow_down
                              : Icons.keyboard_arrow_right),
                      size: 18,
                      color: colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                    const SizedBox(width: 6),
                    if (!isUngrouped)
                      Icon(Icons.folder_outlined,
                          size: 16, color: colorScheme.primary),
                    if (!isUngrouped) const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        section.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.novelTitle.copyWith(
                          fontSize: 14,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                    if (section.bookmarks.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '${section.bookmarks.length}',
                          style: TextStyle(
                            fontSize: 11,
                            color: colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (isExpanded) _buildChildren(colorScheme),
        const Divider(height: 1),
      ],
    );
  }

  Widget _buildChildren(ColorScheme colorScheme) {
    if (section.bookmarks.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(48, 0, 16, 10),
        child: Text(
          '暂无收藏',
          style: TextStyle(
            fontSize: 12,
            color: colorScheme.onSurface.withValues(alpha: 0.4),
          ),
        ),
      );
    }
    return Column(
      children: section.bookmarks
          .map((b) => BookmarkTile(
                bookmark: b,
                onTap: () => onTapBookmark(b),
                onDelete: () => onDeleteBookmark(b.id),
                onRename: (title) => onRenameBookmark(b.id, title),
                onMove: (groupId) => onMoveBookmark(b.id, groupId),
                allGroups: allGroups,
              ))
          .toList(),
    );
  }

  void _showGroupHeaderMenu(BuildContext context) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text('重命名「${section.name}」',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  final newName =
                      await _showRenameGroupDialog(context, section.name);
                  if (newName != null && newName.isNotEmpty) {
                    onRenameGroup(section.id, newName);
                  }
                },
              ),
              ListTile(
                leading: Icon(Icons.delete_outline,
                    color: Theme.of(context).colorScheme.error),
                title: Text('删除「${section.name}」',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: const Text('组内收藏将归入「未分组」'),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  final confirmed = await _confirmDeleteGroup(
                      context, section.name, section.bookmarks.length);
                  if (confirmed == true) {
                    onDeleteGroup(section.id);
                  }
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<String?> _showRenameGroupDialog(
      BuildContext context, String currentName) async {
    return TextPromptDialog.show(
      context,
      title: '重命名分组',
      label: '分组名',
      initialValue: currentName,
      confirmText: '保存',
    );
  }

  Future<bool?> _confirmDeleteGroup(
      BuildContext context, String name, int count) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除分组'),
        content: Text(
          count == 0
              ? '确定删除「$name」吗？'
              : '确定删除「$name」吗？\n组内 $count 条收藏将归入「未分组」。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// 单个收藏项
// ============================================================

class BookmarkTile extends StatelessWidget {
  final Bookmark bookmark;
  final VoidCallback onTap;
  final VoidCallback onDelete;
  final void Function(String title) onRename;
  final void Function(String? groupId) onMove;
  final List<BookmarkGroup> allGroups;

  const BookmarkTile({
    required this.bookmark,
    required this.onTap,
    required this.onDelete,
    required this.onRename,
    required this.onMove,
    required this.allGroups,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Dismissible(
      key: ValueKey(bookmark.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: colorScheme.error,
        child: Icon(Icons.delete_outline, color: colorScheme.onError),
      ),
      confirmDismiss: (_) => _confirmDeleteBookmark(context, bookmark),
      onDismissed: (_) => onDelete(),
      child: ListTile(
        dense: true,
        leading: Icon(Icons.language, size: 20, color: colorScheme.primary),
        title: Text(
          bookmark.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.novelTitle.copyWith(
            fontSize: 14,
            color: colorScheme.onSurface,
          ),
        ),
        subtitle: Text(
          bookmark.url,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.metaItalic.copyWith(
            fontSize: 11,
            color: context.appColors.inkSoft,
          ),
        ),
        trailing: IconButton(
          icon: Icon(Icons.close,
              size: 18, color: colorScheme.onSurface.withValues(alpha: 0.4)),
          tooltip: '删除',
          onPressed: () async {
            final confirmed = await _confirmDeleteBookmark(context, bookmark);
            if (confirmed == true) onDelete();
          },
        ),
        onTap: onTap,
        onLongPress: () => _showBookmarkMenu(context),
      ),
    );
  }

  /// 弹出「删除收藏」确认对话框。
  /// 返回 true = 用户确认删除；false / null = 用户取消或直接关闭对话框。
  Future<bool?> _confirmDeleteBookmark(
      BuildContext context, Bookmark bookmark) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除收藏'),
        content: Text('确定删除「${bookmark.title}」吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }

  void _showBookmarkMenu(BuildContext context) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    bookmark.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(sheetCtx).colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('重命名'),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  final newTitle =
                      await _showRenameDialog(context, bookmark.title);
                  if (newTitle != null && newTitle.isNotEmpty) {
                    onRename(newTitle);
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.drive_file_move_outline),
                title: const Text('移动到分组'),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  final targetGroupId = await _showMoveDialog(context);
                  // null = 用户取消；'__ungrouped__' sentinel 转回 null = 未分组
                  if (targetGroupId == null) return;
                  onMove(targetGroupId == moveToUngroupedSentinel
                      ? null
                      : targetGroupId);
                },
              ),
              ListTile(
                leading: Icon(Icons.delete_outline,
                    color: Theme.of(context).colorScheme.error),
                title: const Text('删除'),
                onTap: () async {
                  Navigator.pop(sheetCtx);
                  final confirmed =
                      await _confirmDeleteBookmark(context, bookmark);
                  if (confirmed == true) onDelete();
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  /// 重命名对话框。返回 null 表示取消；非空字符串为新标题。
  Future<String?> _showRenameDialog(BuildContext context, String current) {
    return TextPromptDialog.show(
      context,
      title: '重命名收藏',
      label: '标题',
      initialValue: current,
      confirmText: '保存',
    );
  }

  /// 选择目标分组。
  /// - 返回 `null`：用户取消（关闭面板未选择）
  /// - 返回 [moveToUngroupedSentinel]：用户选择了「未分组」
  /// - 返回真实 groupId：用户选择了某个分组
  Future<String?> _showMoveDialog(BuildContext context) async {
    return showModalBottomSheet<String?>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetCtx) {
        final colorScheme = Theme.of(sheetCtx).colorScheme;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '移动到分组',
                    style: AppTypography.novelTitle.copyWith(
                      fontSize: 16,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.inbox_outlined),
                title: const Text('未分组'),
                trailing: bookmark.groupId == null
                    ? Icon(Icons.check, color: colorScheme.primary)
                    : null,
                selected: bookmark.groupId == null,
                onTap: () => Navigator.pop(sheetCtx, moveToUngroupedSentinel),
              ),
              ...allGroups.map(
                (g) => ListTile(
                  dense: true,
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(g.name,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: bookmark.groupId == g.id
                      ? Icon(Icons.check, color: colorScheme.primary)
                      : null,
                  selected: bookmark.groupId == g.id,
                  onTap: () => Navigator.pop(sheetCtx, g.id),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }
}
