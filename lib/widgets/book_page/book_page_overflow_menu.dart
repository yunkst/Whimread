import 'package:flutter/material.dart';

/// 作品页 ⋯ 菜单：加入/移出书架 / 刷新章节 / 清除缓存 / 编辑书名 / 设置封面
class BookPageOverflowMenu extends StatelessWidget {
  final bool isInBookshelf;
  final bool isCustomNovel;
  final VoidCallback onToggleBookshelf;
  final VoidCallback onClearCache;
  final VoidCallback onRefresh;
  final VoidCallback onEditTitle;
  final VoidCallback onSetCover;

  const BookPageOverflowMenu({
    super.key,
    required this.isInBookshelf,
    required this.isCustomNovel,
    required this.onToggleBookshelf,
    required this.onClearCache,
    required this.onRefresh,
    required this.onEditTitle,
    required this.onSetCover,
  });

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      onSelected: (value) {
        switch (value) {
          case 'toggle_bookshelf':
            onToggleBookshelf();
            break;
          case 'clear_cache':
            onClearCache();
            break;
          case 'refresh':
            onRefresh();
            break;
          case 'edit_title':
            onEditTitle();
            break;
          case 'set_cover':
            onSetCover();
            break;
        }
      },
      itemBuilder: (context) {
        return [
          PopupMenuItem(
            value: 'toggle_bookshelf',
            child: Row(children: [
              Icon(isInBookshelf ? Icons.bookmark : Icons.bookmark_border),
              const SizedBox(width: 8),
              Text(isInBookshelf ? '移出书架' : '加入书架'),
            ]),
          ),
          if (!isCustomNovel)
            const PopupMenuItem(
              value: 'refresh',
              child: Row(children: [
                Icon(Icons.refresh),
                SizedBox(width: 8),
                Text('刷新章节'),
              ]),
            ),
          const PopupMenuItem(
            value: 'clear_cache',
            child: Row(children: [
              Icon(Icons.clear_all),
              SizedBox(width: 8),
              Text('清除缓存'),
            ]),
          ),
          const PopupMenuItem(
            value: 'edit_title',
            child: Row(children: [
              Icon(Icons.edit_outlined),
              SizedBox(width: 8),
              Text('编辑书名'),
            ]),
          ),
          const PopupMenuItem(
            value: 'set_cover',
            child: Row(children: [
              Icon(Icons.image_outlined),
              SizedBox(width: 8),
              Text('设置封面'),
            ]),
          ),
        ];
      },
    );
  }
}
