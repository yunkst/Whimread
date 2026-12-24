import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/widgets/common/library_app_bar.dart';

void main() {
  for (final decorated in [false, true]) {
    testWidgets('${decorated ? '装饰' : '简洁'}标题栏长标题与大字号不溢出', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [AppColors.light]),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            appBar: LibraryAppBar(
              title: '一个非常非常长的网络小说书名用于验证标题栏在系统大字号下仍然不会溢出',
              subtitle: decorated ? '随 心 阅 读 · WHIMREAD' : null,
            ),
            body: const SizedBox.expand(),
          ),
        ),
      ));

      expect(tester.takeException(), isNull);
      final title = find.textContaining('一个非常非常长');
      expect(title, findsOneWidget);
      final text = tester.widget<Text>(title);
      expect(text.maxLines, 1);
      expect(text.overflow, TextOverflow.ellipsis);
    });
  }
}
