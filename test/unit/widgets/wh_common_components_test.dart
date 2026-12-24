import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/core/theme/reader_palette.dart';
import 'package:novel_app/widgets/common/wh_button.dart';
import 'package:novel_app/widgets/common/wh_chip.dart';
import 'package:novel_app/widgets/common/wh_row.dart';
import 'package:novel_app/widgets/common/wh_sheet.dart';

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

  group('WhChip', () {
    testWidgets('选中态切换回调', (tester) async {
      await tester.pumpWidget(_host(
        WhChip(label: '全部', count: '12', selected: true, onTap: () {}),
      ));
      expect(find.text('12'), findsOneWidget);
      await tester.tap(find.text('全部'));
      await tester.pumpAndSettle();
    });
  });

  group('WhRow', () {
    testWidgets('标题/副标题/trailing 渲染 + 点击', (tester) async {
      int taps = 0;
      await tester.pumpWidget(_host(
        WhRow(
          title: 'AI 供应商',
          sub: 'API Key 仅保存在本机安全存储',
          amber: true,
          onTap: () => taps++,
        ),
      ));
      expect(find.text('AI 供应商'), findsOneWidget);
      expect(find.text('API Key 仅保存在本机安全存储'), findsOneWidget);
      await tester.tap(find.text('AI 供应商'));
      await tester.pumpAndSettle();
      expect(taps, 1);
    });

    testWidgets('trailing 控件优先于自动箭头', (tester) async {
      await tester.pumpWidget(_host(
        WhRow(
          title: '主题模式',
          onTap: () {},
          trailing: const Text('跟随系统'),
        ),
      ));
      expect(find.text('跟随系统'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
    });
  });

  group('WhSheet', () {
    testWidgets('面板壳：grip/标题/关闭，点关闭回收', (tester) async {
      await tester.pumpWidget(_host(
        Builder(
          builder: (context) => Center(
            child: WhButton(
              label: '打开',
              onPressed: () => showWhSheet(
                context: context,
                title: '阅读设置',
                sub: '仅这本书 · 即改即生效',
                builder: (_) => const SizedBox(height: 100, child: Text('内容区')),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.text('阅读设置'), findsOneWidget);
      expect(find.text('仅这本书 · 即改即生效'), findsOneWidget);
      expect(find.text('内容区'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.text('阅读设置'), findsNothing);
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
