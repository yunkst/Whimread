// ignore_for_file: lines_longer_than_80_chars

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/core/theme/reader_palette.dart';
import 'package:novel_app/models/reader_display_settings.dart';
import 'package:novel_app/widgets/reader/reader_settings_sheet.dart';

/// Aa 设置面板测试：即改即见、全局作用域、排版参数、阅读方式与动画分层。
Widget _host({
  required ReaderDisplaySettings settings,
  required ValueChanged<ReaderDisplaySettings> onChanged,
  Future<ReaderDisplaySettings> Function()? onReset,
  double scrollSpeed = 1.0,
  ValueChanged<double>? onScrollSpeedChanged,
  double textBrightness = 1.0,
  ValueChanged<double>? onTextBrightnessChanged,
  bool tapToTurnPages = true,
  ValueChanged<bool>? onTapToTurnPagesChanged,
}) {
  return MaterialApp(
    theme: ThemeData(extensions: const [AppColors.light]),
    home: Scaffold(
      body: ReaderSettingsPanel(
        settings: settings,
        onChanged: onChanged,
        onReset: onReset ?? () async => const ReaderDisplaySettings(),
        scrollSpeed: scrollSpeed,
        onScrollSpeedChanged: onScrollSpeedChanged,
        textBrightness: textBrightness,
        onTextBrightnessChanged: onTextBrightnessChanged,
        tapToTurnPages: tapToTurnPages,
        onTapToTurnPagesChanged: onTapToTurnPagesChanged,
      ),
    ),
  );
}

void main() {
  testWidgets('面板没有确定或设为默认按钮（全局即改即见）', (tester) async {
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(),
      onChanged: (_) {},
    ));
    expect(find.text('确定'), findsNothing);
    expect(find.text('设为默认'), findsNothing);
    expect(find.text('阅读设置'), findsNothing); // 标题在宿主壳
    expect(find.text('字体'), findsNWidgets(2));
    expect(find.text('版式'), findsOneWidget);
    expect(find.text('翻页'), findsOneWidget);
    expect(find.text('恢复默认'), findsOneWidget);
  });

  testWidgets('A＋ 步进字号并回调生效值', (tester) async {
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
    expect(find.text('19'), findsNWidgets(2));
  });

  testWidgets('A− 有下限（12）', (tester) async {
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

  testWidgets('版式页选夜间背景 → 回调携带新背景', (tester) async {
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

  testWidgets('滚动方式展示滚动速度与文字亮度', (tester) async {
    double? speed;
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(
        contentMode: ReaderContentMode.scroll,
      ),
      onChanged: (_) {},
      scrollSpeed: 2.0,
      onScrollSpeedChanged: (v) => speed = v,
    ));
    await tester.tap(find.text('翻页'));
    await tester.pump();
    expect(find.text('滚动速度'), findsOneWidget);
    expect(find.text('文字亮度'), findsOneWidget);
    await tester.drag(find.byType(Slider).first, const Offset(40, 0));
    await tester.pump();
    expect(speed, isNotNull);
  });

  testWidgets('分页方式与翻页动画分层展示', (tester) async {
    ReaderDisplaySettings? changed;
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(),
      onChanged: (s) => changed = s,
    ));
    await tester.tap(find.text('翻页'));
    await tester.pump();
    expect(find.text('阅读方式'), findsOneWidget);
    expect(find.text('翻页动画'), findsOneWidget);
    expect(find.text('覆盖'), findsOneWidget);
    expect(find.text('平移'), findsOneWidget);
    expect(find.text('无'), findsOneWidget);
    expect(find.text('滚动速度'), findsNothing);

    await tester.tap(find.text('平移'));
    await tester.pump();
    expect(changed!.pageTurnAnimation, ReaderPageTurnAnimation.slide);
  });

  testWidgets('从滚动切到分页后滚动专属滑杆立即消失', (tester) async {
    ReaderDisplaySettings? changed;
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(
        contentMode: ReaderContentMode.scroll,
      ),
      onChanged: (s) => changed = s,
    ));
    await tester.tap(find.text('翻页'));
    await tester.pump();
    expect(find.text('滚动速度'), findsOneWidget);
    await tester.tap(find.text('分页'));
    await tester.pump();
    expect(changed!.contentMode, ReaderContentMode.paged);
    expect(find.text('滚动速度'), findsNothing);
    expect(find.text('翻页动画'), findsOneWidget);
  });

  testWidgets('A＋ 后面板数值单帧即时刷新', (tester) async {
    ReaderDisplaySettings? changed;
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(fontSize: 18),
      onChanged: (s) => changed = s,
    ));
    await tester.tap(find.text('A＋'));
    await tester.pump();
    expect(changed!.fontSize, 19);
    expect(find.text('19'), findsNWidgets(2));
  });

  testWidgets('点击翻页区图示为三等分并带点击左右区域翻页开关', (tester) async {
    bool? toggled;
    ReaderDisplaySettings settings = const ReaderDisplaySettings();
    await tester.pumpWidget(_host(
      settings: settings,
      onChanged: (s) => settings = s,
      onTapToTurnPagesChanged: (v) => toggled = v,
    ));
    await tester.tap(find.text('翻页'));
    await tester.pump();

    expect(find.text('上一页（左 1/3）'), findsOneWidget);
    expect(find.text('呼出菜单（中 1/3）'), findsOneWidget);
    expect(find.text('下一页（右 1/3）'), findsOneWidget);
    final prevSize =
        tester.getSize(find.byKey(const ValueKey('reader_tap_zone_prev')));
    final menuSize =
        tester.getSize(find.byKey(const ValueKey('reader_tap_zone_menu')));
    final nextSize =
        tester.getSize(find.byKey(const ValueKey('reader_tap_zone_next')));
    expect(prevSize.width, closeTo(menuSize.width, 0.01));
    expect(menuSize.width, closeTo(nextSize.width, 0.01));

    expect(find.text('点击左右区域翻页'), findsOneWidget);
    expect(find.byType(Switch), findsNWidgets(1));
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(toggled, isFalse);
    expect(settings.tapToTurnPages, isFalse);
    expect(find.text('点击左右区域翻页'), findsOneWidget);
  });

  testWidgets('初始 tapToTurnPages=false 时开关展示关闭态', (tester) async {
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(tapToTurnPages: false),
      onChanged: (_) {},
    ));
    await tester.tap(find.text('翻页'));
    await tester.pump();
    final sw = tester.widget<Switch>(find.byType(Switch));
    expect(sw.value, isFalse);
  });

  testWidgets('恢复默认：回调返回默认设置后面板立即跟随', (tester) async {
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(fontSize: 22),
      onChanged: (_) {},
      onReset: () async => const ReaderDisplaySettings(fontSize: 18),
    ));
    expect(find.text('22'), findsNWidgets(2));
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(find.text('22'), findsNothing);
    expect(find.text('18'), findsNWidgets(2));
  });

  testWidgets('恢复默认失败时提示错误且不抛出未捕获异常', (tester) async {
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(fontSize: 22),
      onChanged: (_) {},
      onReset: () async => throw StateError('reset failed'),
    ));
    await tester.tap(find.text('恢复默认'));
    await tester.pump();

    expect(find.textContaining('reset failed'), findsOneWidget);
    expect(find.text('22'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('即时保存失败时提示错误且保留本地选择', (tester) async {
    await tester.pumpWidget(_host(
      settings: const ReaderDisplaySettings(fontSize: 18),
      onChanged: (_) async => throw StateError('save failed'),
    ));
    await tester.tap(find.text('A＋'));
    await tester.pump();

    expect(find.textContaining('save failed'), findsOneWidget);
    expect(find.text('19'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
}
