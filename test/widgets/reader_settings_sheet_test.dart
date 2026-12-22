// ignore_for_file: lines_longer_than_80_chars

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/core/theme/reader_palette.dart';
import 'package:novel_app/models/reader_display_settings.dart';
import 'package:novel_app/widgets/reader/reader_settings_sheet.dart';

/// Aa 设置面板测试：即改即见（无确定按钮）、字号步进、背景选择、
/// 滚动模式独有滑杆、恢复默认/设为默认回调。
Widget _host({
  required ReaderDisplaySettings settings,
  required ValueChanged<ReaderDisplaySettings> onChanged,
  Future<ReaderDisplaySettings> Function()? onReset,
  Future<ReaderDisplaySettings> Function()? onSaveAsDefault,
  double scrollSpeed = 1.0,
  ValueChanged<double>? onScrollSpeedChanged,
  double textBrightness = 1.0,
  ValueChanged<double>? onTextBrightnessChanged,
}) {
  return MaterialApp(
    theme: ThemeData(extensions: const [AppColors.light]),
    home: Scaffold(
      body: ReaderSettingsPanel(
        settings: settings,
        onChanged: onChanged,
        onReset: onReset ??
            () async => const ReaderDisplaySettings(),
        onSaveAsDefault: onSaveAsDefault ??
            () async => const ReaderDisplaySettings(),
        scrollSpeed: scrollSpeed,
        onScrollSpeedChanged: onScrollSpeedChanged,
        textBrightness: textBrightness,
        onTextBrightnessChanged: onTextBrightnessChanged,
      ),
    ),
  );
}

void main() {
  testWidgets('面板没有「确定」按钮（即改即见语义）', (tester) async {
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(),
      onChanged: (_) {},
    ));
    expect(find.text('确定'), findsNothing);
    expect(find.text('阅读设置'), findsNothing); // 标题在宿主壳，不在面板内
    expect(find.text('字体'), findsNWidgets(2)); // 页签 + 小节标题
    expect(find.text('版式'), findsOneWidget);
    expect(find.text('翻页'), findsOneWidget);
    expect(find.text('恢复默认'), findsOneWidget);
    expect(find.text('设为默认'), findsOneWidget);
  });

  testWidgets('A＋ 步进字号并回调生效值', (tester) async {
    // 受控组件：父层（阅读器）回灌 settings，面板显示跟随
    ReaderDisplaySettings settings = const ReaderDisplaySettings(fontSize: 18);
    await tester.pumpWidget(_host(
      settings: settings,
      onChanged: (s) => settings = s,
    ));
    await tester.tap(find.text('A＋'));
    await tester.pumpWidget(_host(
      settings: settings,
      onChanged: (s) => settings = s,
    ));
    expect(settings.fontSize, 19);
    expect(find.text('19'), findsNWidgets(2)); // 字号 detail + 大号读数
  });

  testWidgets('A− 有下限（12）：连点 20 次停在 12', (tester) async {
    ReaderDisplaySettings settings = const ReaderDisplaySettings(fontSize: 18);
    await tester.pumpWidget(_host(
      settings: settings,
      onChanged: (s) => settings = s,
    ));
    for (int i = 0; i < 20 && settings.fontSize > 12; i++) {
      await tester.tap(find.text('A−'));
      await tester.pumpWidget(_host(
        settings: settings,
        onChanged: (s) => settings = s,
      ));
    }
    expect(settings.fontSize, 12);
  });

  testWidgets('切到版式页选背景 → 回调携带新背景', (tester) async {
    ReaderDisplaySettings? changed;
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(),
      onChanged: (s) => changed = s,
    ));
    await tester.tap(find.text('版式'));
    await tester.pump();
    await tester.tap(find.text('夜间'));
    await tester.pump();
    expect(changed!.background, ReaderBackground.night);
  });

  testWidgets('切到翻页页选滚动模式 → 展示滚动速度/文字亮度滑杆', (tester) async {
    double? speed;
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(pageMode: ReaderPageMode.scroll),
      onChanged: (_) {},
      scrollSpeed: 2.0,
      onScrollSpeedChanged: (v) => speed = v,
    ));
    // 先点「翻页」页签（默认字体页）
    await tester.tap(find.text('翻页'));
    await tester.pump();
    expect(find.text('滚动速度'), findsOneWidget);
    expect(find.text('文字亮度'), findsOneWidget);
    // 拖一下滑杆
    final sliderFinder = find.byType(Slider).first;
    await tester.drag(sliderFinder, const Offset(40, 0));
    await tester.pump();
    expect(speed, isNotNull);
  });

  testWidgets('翻页页签非滚动模式不显示旧滑杆，且有仿真提示', (tester) async {
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(pageMode: ReaderPageMode.cover),
      onChanged: (_) {},
    ));
    await tester.tap(find.text('翻页'));
    await tester.pump();
    expect(find.text('滚动速度'), findsNothing);
    expect(find.textContaining('仿真翻页'), findsOneWidget);
    expect(find.text('覆盖'), findsOneWidget);
  });

  testWidgets('A＋ 后面板数值单帧即时刷新（无需父层回灌）', (tester) async {
    // 回归：面板打开期间显示为打开时快照（stale），点击生效但数字不动，
    // 用户会连点。修复后面板内部即时反映。
    ReaderDisplaySettings? changed;
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(fontSize: 18),
      onChanged: (s) => changed = s,
    ));
    await tester.tap(find.text('A＋'));
    await tester.pump();
    expect(changed!.fontSize, 19);
    expect(find.text('19'), findsNWidgets(2)); // 字号 detail + 大号读数
  });

  testWidgets('翻页页签：点「覆盖」后滚动专属滑杆即时消失（选中态刷新）',
      (tester) async {
    ReaderDisplaySettings? changed;
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(pageMode: ReaderPageMode.scroll),
      onChanged: (s) => changed = s,
    ));
    await tester.tap(find.text('翻页'));
    await tester.pump();
    expect(find.text('滚动速度'), findsOneWidget); // 滚动模式下展示
    await tester.tap(find.text('覆盖'));
    await tester.pump();
    expect(changed!.pageMode, ReaderPageMode.cover);
    expect(find.text('滚动速度'), findsNothing,
        reason: '切到覆盖后面板即时反映，滚动专属滑杆应立即隐藏');
    expect(find.text('仿真翻页需要原生着色器，将在后续版本提供'),
        findsOneWidget);
  });

  testWidgets('恢复默认：回调返回默认设置后面板立即回到默认显示', (tester) async {
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(fontSize: 22),
      onChanged: (_) {},
      onReset: () async => const ReaderDisplaySettings(fontSize: 18),
    ));
    expect(find.text('22'), findsNWidgets(2)); // 字号 detail + 大号读数
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(find.text('22'), findsNothing);
    expect(find.text('18'), findsNWidgets(2));
  });
}
