import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/utils/toast_utils.dart';
import 'package:novel_app/widgets/common/wh_button.dart';
import 'package:novel_app/widgets/common/wh_chip.dart';

Widget _host(Widget child) => MaterialApp(
      theme: ThemeData(extensions: const [AppColors.light]),
      home: Scaffold(body: child),
    );

void main() {
  testWidgets('带 context 的提示统一渲染为 Material SnackBar', (tester) async {
    late BuildContext pageContext;
    await tester.pumpWidget(_host(Builder(builder: (context) {
      pageContext = context;
      return const SizedBox.expand();
    })));

    ToastUtils.showInfo('已保存', context: pageContext);
    await tester.pump();

    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('已保存'), findsOneWidget);
  });

  testWidgets('紧凑按钮仍保证 48dp 触控高度并暴露按钮语义', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_host(WhButton(
      label: '编辑',
      height: 36,
      expand: false,
      onPressed: () {},
    )));

    expect(
        tester.getSize(find.byType(WhButton)).height, greaterThanOrEqualTo(48));
    expect(
        tester.getSemantics(find.byType(WhButton)),
        matchesSemantics(
          isButton: true,
          hasTapAction: true,
          hasEnabledState: true,
          isEnabled: true,
          label: '编辑',
        ));
    semantics.dispose();
  });

  testWidgets('筛选 chip 触控高度至少 48dp 且携带选中语义', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_host(WhChip(
      label: '在读',
      count: '3',
      selected: true,
      onTap: () {},
    )));

    expect(
        tester.getSize(find.byType(WhChip)).height, greaterThanOrEqualTo(48));
    expect(
      tester.getSemantics(find.byType(WhChip)),
      matchesSemantics(
        isButton: true,
        isEnabled: true,
        hasEnabledState: true,
        isSelected: true,
        hasSelectedState: true,
        hasTapAction: true,
        label: '在读，3',
      ),
    );
    semantics.dispose();
  });
}
