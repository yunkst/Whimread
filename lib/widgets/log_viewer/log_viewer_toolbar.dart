import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/log_level_colors.dart';
import '../../services/logger_service.dart';

/// PopupMenuItem 对 value:null 会跳过点击，用稳定 sentinel 表示「全部」。
const Object _kNoFilterSentinel = Object();

T? _decodeNoFilter<T>(Object? value) =>
    identical(value, _kNoFilterSentinel) ? null : value as T?;

/// AppBar 动作按钮组；业务动作仍由 LogViewerScreen 执行。
List<Widget> buildLogViewerAppBarActions({
  required AppColors appColors,
  required bool isExporting,
  required VoidCallback onSearch,
  required VoidCallback onExportProblemReport,
  required ValueChanged<LogLevel?> onLevelChanged,
  required ValueChanged<LogCategory?> onCategoryChanged,
  required VoidCallback onExportLogs,
  required VoidCallback onCopyAllLogs,
  required VoidCallback onClearLogs,
}) {
  return [
    IconButton(
      icon: const Icon(Icons.search),
      onPressed: onSearch,
      tooltip: '搜索日志',
    ),
    // 问题报告按钮（bug 闭环取证：通用日志 + LLM 调用 + 版本合一）
    IconButton(
      icon: const Icon(Icons.bug_report_outlined),
      onPressed: onExportProblemReport,
      tooltip: '导出问题报告',
    ),
    PopupMenuButton<Object?>(
      icon: const Icon(Icons.category_outlined),
      tooltip: '按分类过滤',
      onSelected: (value) =>
          onCategoryChanged(_decodeNoFilter<LogCategory>(value)),
      itemBuilder: (context) => _buildCategoryMenuItems(),
    ),
    PopupMenuButton<Object?>(
      icon: const Icon(Icons.filter_list),
      tooltip: '按级别过滤',
      onSelected: (value) => onLevelChanged(_decodeNoFilter<LogLevel>(value)),
      itemBuilder: (context) => _buildLevelMenuItems(appColors),
    ),
    IconButton(
      icon: isExporting
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.file_download),
      onPressed: isExporting ? null : onExportLogs,
      tooltip: '导出日志文件',
    ),
    IconButton(
      icon: const Icon(Icons.copy),
      onPressed: onCopyAllLogs,
      tooltip: '复制全部日志',
    ),
    IconButton(
      icon: const Icon(Icons.delete_outline),
      onPressed: onClearLogs,
      tooltip: '清空日志',
    ),
  ];
}

/// 分类菜单：「全部分类」sentinel 项 + 分隔线 + 各分类色点。
List<PopupMenuEntry<Object?>> _buildCategoryMenuItems() {
  return [
    const PopupMenuItem<Object?>(
      value: _kNoFilterSentinel,
      child: Text('全部分类'),
    ),
    const PopupMenuDivider(),
    ...LogCategory.values.map(
      (category) => PopupMenuItem<Object?>(
        value: category,
        child: Row(
          children: [
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: LogLevelColors.categoryColor(category),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Text(category.label),
          ],
        ),
      ),
    ),
  ];
}

/// 级别菜单：「全部级别」sentinel 项 + 分隔线 + 各级别彩色图标。
List<PopupMenuEntry<Object?>> _buildLevelMenuItems(AppColors appColors) {
  return [
    const PopupMenuItem<Object?>(
      value: _kNoFilterSentinel,
      child: Text('全部级别'),
    ),
    const PopupMenuDivider(),
    ...LogLevel.values.map(
      (level) => PopupMenuItem<Object?>(
        value: level,
        child: Row(
          children: [
            Icon(level.icon,
                size: 18, color: LogLevelColors.levelColor(level, appColors)),
            const SizedBox(width: 8),
            Text(level.label),
          ],
        ),
      ),
    ),
  ];
}

/// 过滤状态提示栏：当前过滤 Chip + 结果计数。
/// 删除单个条件与清除全部的回调分别由 Screen 提供。
class LogViewerFilterBar extends StatelessWidget {
  final LogLevel? selectedLevel;
  final LogCategory? selectedCategory;
  final String searchQuery;
  final int resultCount;
  final VoidCallback onClearAll;
  final VoidCallback onClearLevel;
  final VoidCallback onClearCategory;
  final VoidCallback onClearSearch;

  const LogViewerFilterBar({
    super.key,
    required this.selectedLevel,
    required this.selectedCategory,
    required this.searchQuery,
    required this.resultCount,
    required this.onClearAll,
    required this.onClearLevel,
    required this.onClearCategory,
    required this.onClearSearch,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (selectedLevel != null) _buildLevelChip(context),
                if (selectedCategory != null) _buildCategoryChip(context),
                if (searchQuery.isNotEmpty) _buildSearchChip(context),
                TextButton(
                  onPressed: onClearAll,
                  child: const Text('清除全部'),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$resultCount 条',
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.onSecondaryContainer,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLevelChip(BuildContext context) {
    return Chip(
      label: Text(
        '级别: ${selectedLevel!.label}',
        style: const TextStyle(fontSize: 11),
      ),
      avatar: Icon(
        selectedLevel!.icon,
        size: 14,
        color: LogLevelColors.levelColor(selectedLevel!, context.appColors),
      ),
      onDeleted: onClearLevel,
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _buildCategoryChip(BuildContext context) {
    return Chip(
      label: Text(
        '分类: ${selectedCategory!.label}',
        style: const TextStyle(fontSize: 11),
      ),
      avatar: Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: LogLevelColors.categoryColor(selectedCategory!),
          shape: BoxShape.circle,
        ),
      ),
      onDeleted: onClearCategory,
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _buildSearchChip(BuildContext context) {
    return Chip(
      label: Text(
        '搜索: $searchQuery',
        style: const TextStyle(fontSize: 11),
      ),
      avatar: const Icon(Icons.search, size: 14),
      onDeleted: onClearSearch,
      visualDensity: VisualDensity.compact,
    );
  }
}
