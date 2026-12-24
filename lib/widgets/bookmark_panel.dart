import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/webview_providers.dart';
import '../../core/theme/app_typography.dart';
import '../../services/bookmark_service.dart';
import 'bookmarks/bookmark_add_dialog.dart';
import 'bookmarks/bookmark_empty_state.dart';
import 'bookmarks/bookmark_group_management_sheet.dart';
import 'bookmarks/bookmark_list_section.dart';

/// 收藏夹弹出面板
///
/// 功能：
/// - 按分组折叠展示收藏
/// - 「未分组」始终作为最后一个分组展示
/// - 点击收藏项跳转到对应 URL
/// - 长按收藏项 → 重命名 / 移动分组 / 删除
/// - 顶部新增「管理分组」入口
class BookmarkPanel extends ConsumerStatefulWidget {
  /// 点击收藏项时的回调（跳转 URL）
  final void Function(String url) onNavigate;

  const BookmarkPanel({super.key, required this.onNavigate});

  @override
  ConsumerState<BookmarkPanel> createState() => _BookmarkPanelState();
}

/// 「未分组」的虚拟分组 ID（在分组列表里用于唯一标识）
const String _kUngroupedGroupId = '__ungrouped__';

class _BookmarkPanelState extends ConsumerState<BookmarkPanel> {
  /// 当前展开的分组 ID 集合（null = 无）。
  /// 全部 null 时表示首次进入，后续默认全部展开。
  Set<String>? _expandedGroupIds;

  @override
  Widget build(BuildContext context) {
    final bookmarksAsync = ref.watch(bookmarkListProvider);
    final groupsAsync = ref.watch(bookmarkGroupListProvider);
    final currentUrl = ref.watch(webviewCurrentUrlProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.7,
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
          // 标题栏
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Icon(Icons.bookmark, size: 20, color: colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  '收藏夹',
                  style: AppTypography.novelTitle.copyWith(
                    fontSize: 16,
                    color: colorScheme.onSurface,
                  ),
                ),
                const Spacer(),
                // 管理分组按钮
                IconButton(
                  icon: Icon(
                    Icons.folder_open,
                    size: 22,
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                  tooltip: '管理分组',
                  onPressed: () => _showGroupManagement(context),
                ),
                // 添加当前页面
                AddBookmarkButton(currentUrl: currentUrl),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const Divider(height: 1),
          // 收藏列表
          Flexible(
            child: _buildBookmarkList(bookmarksAsync, groupsAsync, colorScheme),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // 收藏列表（按分组）
  // ============================================================

  Widget _buildBookmarkList(
    AsyncValue<List<Bookmark>> bookmarksAsync,
    AsyncValue<List<BookmarkGroup>> groupsAsync,
    ColorScheme colorScheme,
  ) {
    if (bookmarksAsync is AsyncLoading || groupsAsync is AsyncLoading) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (bookmarksAsync is AsyncError) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Text('加载失败', style: TextStyle(color: colorScheme.error)),
        ),
      );
    }
    final bookmarks = bookmarksAsync.value ?? const <Bookmark>[];
    final groups = groupsAsync.value ?? const <BookmarkGroup>[];

    if (bookmarks.isEmpty && groups.isEmpty) {
      return BookmarkEmptyState(colorScheme: colorScheme);
    }

    // 把收藏按 groupId 分桶；null 桶归入「未分组」
    final byGroupId = <String, List<Bookmark>>{};
    final ungrouped = <Bookmark>[];
    for (final b in bookmarks) {
      if (b.groupId == null) {
        ungrouped.add(b);
      } else {
        byGroupId.putIfAbsent(b.groupId!, () => []).add(b);
      }
    }

    // 默认全展开；用户折叠后记忆
    _expandedGroupIds ??= {
      ...groups.map((g) => g.id),
      _kUngroupedGroupId,
    };

    // 分组渲染顺序：先用户分组（按 createdAt 升序），最后「未分组」
    final sections = <BookmarkSection>[];
    for (final g in groups) {
      sections.add(BookmarkSection(
        id: g.id,
        name: g.name,
        bookmarks: byGroupId[g.id] ?? const [],
      ));
    }
    sections.add(BookmarkSection(
      id: _kUngroupedGroupId,
      name: '未分组',
      bookmarks: ungrouped,
    ));

    return ListView.builder(
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: sections.length,
      itemBuilder: (context, index) {
        final section = sections[index];
        return BookmarkSectionTile(
          section: section,
          isExpanded: _expandedGroupIds!.contains(section.id),
          onTapHeader: () => _toggleSection(section.id),
          onTapBookmark: (bookmark) {
            widget.onNavigate(bookmark.url);
            Navigator.of(context).pop();
          },
          onDeleteBookmark: (id) {
            ref.read(bookmarkListProvider.notifier).removeBookmark(id);
          },
          onRenameBookmark: (id, title) {
            ref.read(bookmarkListProvider.notifier).renameBookmark(id, title);
          },
          onMoveBookmark: (id, groupId) {
            ref.read(bookmarkListProvider.notifier).moveBookmark(id, groupId);
          },
          onRenameGroup: (id, name) {
            ref.read(bookmarkGroupListProvider.notifier).renameGroup(id, name);
          },
          onDeleteGroup: (id) {
            ref.read(bookmarkGroupListProvider.notifier).deleteGroup(id);
          },
          allGroups: groups,
          ungroupedSectionId: _kUngroupedGroupId,
        );
      },
    );
  }

  void _toggleSection(String id) {
    final next = Set<String>.from(_expandedGroupIds!);
    if (!next.add(id)) next.remove(id);
    setState(() => _expandedGroupIds = next);
  }

  // ============================================================
  // 分组管理面板
  // ============================================================

  Future<void> _showGroupManagement(BuildContext context) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => const BookmarkGroupManagementSheet(),
    );
  }
}
