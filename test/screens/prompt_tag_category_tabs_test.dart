import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/models/prompt_tag_category.dart';
import 'package:novel_app/screens/prompt_tag/widgets/category_tabs.dart';

void main() {
  testWidgets('手机竖屏：分类编辑/删除菜单固定在可见区域且回调当前分类', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final now = DateTime(2026);
    final categories = List.generate(
      12,
      (index) => PromptTagCategory(
        id: index + 1,
        name: '分类 $index',
        createdAt: now,
        updatedAt: now,
      ),
    );
    final actions = <String>[];
    PromptTagCategory? actionCategory;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CategoryTabs(
            categories: categories,
            selectedCategoryId: 3,
            onSelect: (_) {},
            onAddCategory: () {},
            onCategoryAction: (category, action) {
              actionCategory = category;
              actions.add(action);
            },
          ),
        ),
      ),
    );

    expect(find.byTooltip('编辑或删除当前分类'), findsOneWidget);
    await tester.tap(find.byTooltip('编辑或删除当前分类'));
    await tester.pumpAndSettle();
    expect(find.text('编辑分类'), findsOneWidget);
    expect(find.text('删除分类'), findsOneWidget);

    await tester.tap(find.text('删除分类'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('编辑或删除当前分类'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑分类'));
    await tester.pumpAndSettle();

    expect(actions, ['delete', 'edit']);
    expect(actionCategory?.id, 3);
  });
}
