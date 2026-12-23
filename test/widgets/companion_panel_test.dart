import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/providers/agent_chat_state.dart';
import 'package:novel_app/core/providers/reading_context_providers.dart';
import 'package:novel_app/core/providers/scenario_sessions_provider.dart';
import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/widgets/agent_chat/companion_panel.dart';

void main() {
  testWidgets('伴读面板半屏打开，显示书名章节与快捷动作', (tester) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var bodyTaps = 0;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        readingContextProvider.overrideWith((ref) => const ReadingContext(
              novelTitle: '测试书',
              chapterTitle: '第二章',
              novelUrl: 'custom://test',
              chapterUrl: 'custom://test/2',
              quote: '测试引用',
            )),
        currentSessionProvider.overrideWithValue(null),
        currentChatStateProvider.overrideWithValue(AgentChatState(
          scenarioId: 'writing',
          scenarioDisplayName: '写作助手',
        )),
      ],
      child: MaterialApp(
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFFB8843A), brightness: Brightness.light),
          extensions: const <ThemeExtension<dynamic>>[AppColors.light],
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => bodyTaps++,
                  child: const Text('正文点按'),
                ),
                const SizedBox(height: 80),
                TextButton(
                  onPressed: () => showCompanionPanel(context,
                      fullHeight: false, initialDraft: '关于「测试引用」：'),
                  child: const Text('打开伴读'),
                ),
                TextButton(
                  onPressed: () => showCompanionPanel(context,
                      quote: '测试引用', initialDraft: '关于「测试引用」：'),
                  child: const Text('打开全屏伴读'),
                ),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开伴读'));
    await tester.pumpAndSettle();

    expect(find.text('伴读 · 测试书'), findsOneWidget);
    expect(find.text('本章概要'), findsOneWidget);
    expect(find.text('前情提要'), findsOneWidget);
    expect(find.text('梳理人物'), findsOneWidget);
    expect(find.text('写个番外'), findsOneWidget);
    expect(find.text('续写本章'), findsOneWidget);

    // 半屏 Overlay 不吞上方正文手势（modal sheet 即使透明遮罩也做不到）。
    await tester.tap(find.text('正文点按'));
    expect(bodyTaps, 1);

    await tester.tap(find.text('本章概要'));
    await tester.pump();
    expect(find.widgetWithText(TextField, '问问这本书…'), findsOneWidget);
    final inputRect = tester.getRect(find.widgetWithText(TextField, '问问这本书…'));
    expect(inputRect.bottom, lessThanOrEqualTo(1200),
        reason: '带引用/历史消息时输入框也必须留在半屏可视区内');

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开全屏伴读'));
    await tester.pumpAndSettle();
    final fullInputRect =
        tester.getRect(find.widgetWithText(TextField, '问问这本书…'));
    expect(fullInputRect.bottom, lessThanOrEqualTo(1200));
    expect(tester.takeException(), isNull);
  });
}
