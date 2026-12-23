import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/widgets/reader/selection_menu.dart';

void main() {
  testWidgets('划词菜单全屏屏障与胶囊不竞争 ParentData，问 AI 可点击', (tester) async {
    var asked = false;
    late BuildContext pageContext;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        pageContext = context;
        return const Scaffold(body: SizedBox.expand());
      }),
    ));

    showSelectionMenu(
      context: pageContext,
      anchor: const Offset(200, 500),
      onCopy: () {},
      onHighlight: () {},
      onNote: () {},
      onAskAI: () => asked = true,
      onRewrite: () {},
    );
    await tester.pumpAndSettle();

    expect(find.text('问 AI'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('问 AI'));
    await tester.pumpAndSettle();
    expect(asked, isTrue);
    expect(find.text('问 AI'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
