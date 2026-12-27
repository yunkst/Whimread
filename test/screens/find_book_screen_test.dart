import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/providers/find_book_providers.dart';
import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/screens/find_book_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('找书落地页渲染站点、提示与最近访问空态', (tester) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
              seedColor: Color(0xFFB8843A), brightness: Brightness.light),
          extensions: <ThemeExtension<dynamic>>[AppColors.light],
        ),
        home: FindBookScreen(),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('找书'), findsOneWidget);
    expect(find.text('站点取书 · 自动识别目录'), findsOneWidget);
    expect(find.text('番茄小说'), findsOneWidget);
    expect(find.text('纵横中文网'), findsOneWidget);
    expect(find.text('17K 小说'), findsOneWidget);
    expect(find.text('晋江文学城'), findsOneWidget);
    expect(find.text('还没有浏览记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('管理站点可添加并持久化', (tester) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
              seedColor: Color(0xFFB8843A), brightness: Brightness.light),
          extensions: <ThemeExtension<dynamic>>[AppColors.light],
        ),
        home: FindBookScreen(),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('管理'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, '站点名称'), '新站点');
    await tester.enterText(
        find.widgetWithText(TextField, '站点网址（https://）'), 'https://new.test');
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();

    expect(find.text('新站点'), findsWidgets);
    final container =
        ProviderScope.containerOf(tester.element(find.byType(FindBookScreen)));
    final sites = await container.read(findBookSitesProvider.future);
    expect(sites.any((s) => s.name == '新站点'), isTrue);
    expect(tester.takeException(), isNull);
  });
}
