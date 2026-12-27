import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/widgets/book_page/book_page_side_stories_tab.dart';

void main() {
  testWidgets('已有番外时不再显示错误空状态', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: BookPageSideStoriesTab(
            isOriginal: false,
            sideStoryCount: 2,
            onOpenSideStories: _noop,
          ),
        ),
      ),
    );

    expect(find.text('已挂载 2 部番外'), findsOneWidget);
    expect(find.text('还没有番外'), findsNothing);
    expect(find.text('查看番外'), findsOneWidget);
  });
}

void _noop() {}
