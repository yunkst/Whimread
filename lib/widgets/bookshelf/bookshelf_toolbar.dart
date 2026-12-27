import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/webview_providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../models/bookshelf.dart';
import '../../models/site_script.dart';
import '../../utils/shelf_filter.dart';

/// 书架页头：统计、伴读、视图切换与搜索入口。
/// 状态由 BookshelfScreen 持有，本组件只消费派生数据和回调。
class BookshelfHeader extends StatelessWidget {
  final ShelfViewData viewData;
  final bool gridView;
  final VoidCallback onOpenCompanion;
  final ValueChanged<bool> onGridViewChanged;
  final VoidCallback onActivateSearch;
  final VoidCallback onRefreshShelf;

  const BookshelfHeader({
    super.key,
    required this.viewData,
    required this.gridView,
    required this.onOpenCompanion,
    required this.onGridViewChanged,
    required this.onActivateSearch,
    required this.onRefreshShelf,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final theme = Theme.of(context);
    final readingCount = viewData.countOf(const ShelfFilter.reading());
    final originalCount = viewData.countOf(const ShelfFilter.original());

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 16, 0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(12.5);
          final compact = constraints.maxWidth < 560 || textScale > 17;
          final titleStats = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '书架',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.display.copyWith(color: c.ink),
              ),
              const SizedBox(height: 4),
              Text(
                '${viewData.totalCount} 本 · 在读 $readingCount · 原创 $originalCount',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall
                    ?.copyWith(fontSize: 12.5, color: c.inkSoft),
              ),
            ],
          );
          final actions = _buildActions(c, gridView);

          if (!compact) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: titleStats),
                const SizedBox(width: 8),
                actions,
              ],
            );
          }

          // 窄屏/大字体下操作区独占一行，避免固定宽度按钮挤占标题与统计。
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              titleStats,
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerRight, child: actions),
            ],
          );
        },
      ),
    );
  }

  Widget _buildActions(AppColors c, bool gridView) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        // 伴读固定入口（P4：取代全局悬浮球）
        TextButton.icon(
          onPressed: onOpenCompanion,
          icon: Icon(Icons.auto_awesome, size: 15, color: c.agentAccent),
          label: Text('伴读',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: c.agentAccent)),
          style: TextButton.styleFrom(
            backgroundColor: c.accent2.withValues(alpha: 0.10),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: const StadiumBorder(),
          ),
        ),
        // 双视图切换
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: c.line),
          ),
          padding: const EdgeInsets.all(3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _viewToggle(
                icon: Icons.grid_view_rounded,
                selected: gridView,
                c: c,
                tooltip: '网格视图',
                onTap: () => onGridViewChanged(true),
              ),
              _viewToggle(
                icon: Icons.view_list_rounded,
                selected: !gridView,
                c: c,
                tooltip: '列表视图',
                onTap: () => onGridViewChanged(false),
              ),
            ],
          ),
        ),
        IconButton(
          icon: Icon(Icons.search, size: 22, color: c.ink),
          tooltip: '搜索',
          onPressed: onActivateSearch,
        ),
        // 刷新网站书架：仅当任一域名有 bookshelf_js 缓存脚本时显示
        Consumer(
          builder: (context, ref, _) {
            final scripts =
                ref.watch(siteScriptListProvider).valueOrNull ?? const [];
            final hasBookshelfScript =
                scripts.any((SiteScript s) => s.hasBookshelfJs);
            if (!hasBookshelfScript) return const SizedBox.shrink();
            return IconButton(
              icon: Icon(Icons.cloud_sync_outlined, size: 22, color: c.ink),
              tooltip: '刷新网站书架',
              onPressed: onRefreshShelf,
            );
          },
        ),
      ],
    );
  }

  Widget _viewToggle({
    required IconData icon,
    required bool selected,
    required AppColors c,
    required VoidCallback onTap,
    required String tooltip,
  }) {
    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      icon: Icon(icon, size: 18, color: selected ? c.surface : c.inkSoft),
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: EdgeInsets.zero,
        backgroundColor: selected ? c.ink : Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }
}

/// 常驻搜索条。输入控制器、焦点节点与防抖逻辑仍由 Screen 管理。
class BookshelfSearchBar extends StatelessWidget {
  final bool searching;
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final VoidCallback onActivate;
  final VoidCallback onCancel;

  const BookshelfSearchBar({
    super.key,
    required this.searching,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onActivate,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 4),
      child: Row(
        children: [
          Expanded(
            child: searching
                ? TextField(
                    controller: controller,
                    focusNode: focusNode,
                    style: TextStyle(fontSize: 14, color: c.ink),
                    decoration: InputDecoration(
                      hintText: '搜索书名或作者',
                      hintStyle: TextStyle(fontSize: 14, color: c.inkSoft),
                      prefixIcon:
                          Icon(Icons.search, size: 18, color: c.inkSoft),
                      contentPadding: EdgeInsets.zero,
                      filled: true,
                      fillColor: c.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: c.line),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: c.line),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: c.line2),
                      ),
                      isDense: true,
                    ),
                    onChanged: onChanged,
                  )
                : InkWell(
                    onTap: onActivate,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      height: 40,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: c.line),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.search, size: 18, color: c.inkSoft),
                          const SizedBox(width: 8),
                          Text('搜索书名或作者',
                              style: TextStyle(fontSize: 14, color: c.inkSoft)),
                        ],
                      ),
                    ),
                  ),
          ),
          if (searching) ...[
            const SizedBox(width: 10),
            InkWell(
              onTap: onCancel,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text('取消',
                      style: TextStyle(fontSize: 15, color: c.agentAccent)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 筛选 chips + 行尾排序 chip；计数直接读取书架派生结果。
class BookshelfFilterChips extends StatelessWidget {
  final ShelfViewData viewData;
  final ShelfFilter filter;
  final ShelfSort sort;
  final List<Bookshelf> siteShelves;
  final ValueChanged<ShelfFilter> onFilterChanged;
  final ValueChanged<ShelfSort> onSortChanged;

  const BookshelfFilterChips({
    super.key,
    required this.viewData,
    required this.filter,
    required this.sort,
    required this.siteShelves,
    required this.onFilterChanged,
    required this.onSortChanged,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    Widget chip(
      String label,
      int count,
      bool selected,
      VoidCallback onTap, {
      IconData? icon,
    }) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          constraints: const BoxConstraints(minHeight: 32),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? c.ink : c.surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? c.ink : c.line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14, color: selected ? c.surface : c.inkSoft),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: selected ? c.surface : c.ink,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 11,
                  color:
                      selected ? c.surface.withValues(alpha: 0.75) : c.inkSoft,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      );
    }

    final List<Widget> chips = [
      chip('全部', viewData.totalCount, filter.kind == ShelfFilterKind.all,
          () => onFilterChanged(const ShelfFilter.all())),
      chip(
          '原创',
          viewData.countOf(const ShelfFilter.original()),
          filter.kind == ShelfFilterKind.original,
          () => onFilterChanged(const ShelfFilter.original())),
      chip(
          '在读',
          viewData.countOf(const ShelfFilter.reading()),
          filter.kind == ShelfFilterKind.reading,
          () => onFilterChanged(const ShelfFilter.reading())),
      chip(
          '读完',
          viewData.countOf(const ShelfFilter.finished()),
          filter.kind == ShelfFilterKind.finished,
          () => onFilterChanged(const ShelfFilter.finished())),
      // 动态站点 chips（保留多站点分架能力）
      for (final shelf in siteShelves)
        () {
          final siteFilter = ShelfFilter.site(shelf.domain);
          return chip(
            shelf.name,
            viewData.countOf(siteFilter),
            filter.kind == ShelfFilterKind.site &&
                filter.siteHost == shelf.domain,
            () => onFilterChanged(siteFilter),
          );
        }(),
    ];

    final Widget sortChip = chip(
      sort == ShelfSort.recent ? '最近阅读' : '书名',
      viewData.totalCount,
      false,
      () => onSortChanged(
          sort == ShelfSort.recent ? ShelfSort.title : ShelfSort.recent),
      icon: Icons.swap_vert_rounded,
    );

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(22, 14, 16, 12),
      child: Row(
        children: [
          // 此行在横向 SingleChildScrollView 中宽度无界，不能放 Spacer/Expanded。
          for (final chipWidget in chips)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: chipWidget,
            ),
          sortChip,
        ],
      ),
    );
  }
}
