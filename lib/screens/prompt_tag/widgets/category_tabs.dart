/// 窄屏用：可横滑的分类 Tab 栏
///
/// 从 `prompt_tag_management_screen.dart` 拆分。接收分类列表与选中状态，
/// 通过 [onSelect] 回调通知上层切换分类；通过 [onAddCategory] 回调通知上层新增；
/// 通过 [onCategoryAction] 为当前分类提供窄屏也可达的编辑/删除菜单。
library;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../models/prompt_tag_category.dart';

class CategoryTabs extends StatelessWidget {
  final List<PromptTagCategory> categories;
  final int? selectedCategoryId;
  final ValueChanged<int?> onSelect;
  final VoidCallback onAddCategory;
  final void Function(PromptTagCategory category, String action)
      onCategoryAction;

  const CategoryTabs({
    super.key,
    required this.categories,
    required this.selectedCategoryId,
    required this.onSelect,
    required this.onAddCategory,
    required this.onCategoryAction,
  });

  @override
  Widget build(BuildContext context) {
    if (categories.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Text(
              '暂无分类',
              style: AppTypography.metaItalic.copyWith(
                color: context.appColors.inkSoft,
              ),
            ),
            const SizedBox(width: 12),
            IconButton.outlined(
              onPressed: onAddCategory,
              icon: const Icon(Icons.add, size: 18),
              tooltip: '添加分类',
            ),
          ],
        ),
      );
    }

    PromptTagCategory? selectedCategory;
    for (final category in categories) {
      if (category.id == selectedCategoryId) {
        selectedCategory = category;
        break;
      }
    }

    // 操作按钮固定在滚动区外，避免分类较多时编辑/删除入口被横滑藏起来。
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 12, top: 8, bottom: 8),
              child: Row(
                children: [
                  ...categories.map((cat) => Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(cat.name),
                          selected: cat.id == selectedCategoryId,
                          onSelected: (_) => onSelect(cat.id),
                        ),
                      )),
                ],
              ),
            ),
          ),
          IconButton(
            onPressed: onAddCategory,
            icon: const Icon(Icons.add, size: 20),
            tooltip: '添加分类',
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          if (selectedCategory != null)
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_horiz, size: 20),
              tooltip: '编辑或删除当前分类',
              onSelected: (action) {
                final category = selectedCategory;
                if (category != null) onCategoryAction(category, action);
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'edit', child: Text('编辑分类')),
                PopupMenuItem(value: 'delete', child: Text('删除分类')),
              ],
            ),
        ],
      ),
    );
  }
}
