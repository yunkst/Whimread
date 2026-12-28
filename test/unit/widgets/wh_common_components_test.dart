import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/core/theme/reader_palette.dart';
import 'package:novel_app/widgets/common/wh_button.dart';

/// UI 2.0 基础组件 smoke：渲染不抛异常、交互回调可达、变体映射正确。
Widget _host(Widget child) => MaterialApp(
      theme: ThemeData(
        extensions: const [AppColors.light],
        scaffoldBackgroundColor: AppColors.light.bg,
      ),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  group('WhButton', () {
    testWidgets('primary：墨底纸字，点击回调可达', (tester) async {
      int taps = 0;
      await tester.pumpWidget(_host(
        WhButton(label: '继续阅读', onPressed: () => taps++),
      ));
      expect(taps, 0);
      await tester.tap(find.text('继续阅读'));
      await tester.pumpAndSettle();
      expect(taps, 1);
    });

    testWidgets('onPressed 为 null 时点击不触发', (tester) async {
      int taps = 0;
      await tester.pumpWidget(_host(
        WhButton(label: '禁用', variant: WhButtonVariant.amber),
      ));
      await tester.tap(find.text('禁用'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(taps, 0);
    });

    testWidgets('WhButtonSm 紧凑视觉但保持 48dp 触控高度', (tester) async {
      await tester.pumpWidget(_host(
        WhButtonSm(label: '取消'),
      ));
      final Size size = tester.getSize(find.byType(WhButtonSm));
      expect(size.height, greaterThanOrEqualTo(48));
    });
  });

  group('ReaderBackground', () {
    test('六套背景数值完整，夜间/纯黑为深色', () {
      expect(ReaderBackground.values.length, 6);
      expect(ReaderBackground.paper.isDark, isFalse);
      expect(ReaderBackground.black.isDark, isTrue);
      expect(ReaderBackground.night.isDark, isTrue);
      // 纸白是默认值；未知名称回落纸白
      expect(ReaderBackground.fromName('paper'), ReaderBackground.paper);
      expect(ReaderBackground.fromName('nonexistent'), ReaderBackground.paper);
      expect(ReaderBackground.fromName(null), ReaderBackground.paper);
    });

    test('深色背景的状态栏为亮色图标', () {
      expect(
        ReaderBackground.night.systemOverlayStyle.statusBarIconBrightness,
        Brightness.light,
      );
      expect(
        ReaderBackground.paper.systemOverlayStyle.statusBarIconBrightness,
        Brightness.dark,
      );
    });
  });
}
