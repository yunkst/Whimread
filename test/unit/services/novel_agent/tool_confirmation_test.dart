import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/services/novel_agent/tool_confirmation.dart';
import 'package:novel_app/utils/cancellation_token.dart';
import 'package:novel_app/widgets/common/confirm_dialog.dart';

void main() {
  setUp(LoggerService.resetForTesting);
  tearDown(() {
    ToolConfirmation.handler = null;
    ToolConfirmation.cancellableHandler = null;
    LoggerService.resetForTesting();
  });

  test('未注册 handler（测试/headless）默认放行', () async {
    expect(await ToolConfirmation.request('delete_chapter', const {}), isTrue);
  });

  test('破坏性工具经 handler 确认，拒绝/异常按拒绝处理', () async {
    var called = 0;
    ToolConfirmation.handler = (name, args) async {
      called++;
      return false;
    };
    expect(
      await ToolConfirmation.request('delete_character', const {'id': 1}),
      isFalse,
    );
    expect(called, 1);

    ToolConfirmation.handler = (_, __) async => throw StateError('ui gone');
    expect(await ToolConfirmation.request('delete_chapter', const {}), isFalse);
  });

  test('已取消令牌不调用确认 handler', () async {
    var called = false;
    ToolConfirmation.handler = (_, __) async {
      called = true;
      return true;
    };
    final token = CancellationToken()..cancel();
    expect(
        await ToolConfirmation.request('delete_chapter', const {},
            cancellationToken: token),
        isFalse);
    expect(called, isFalse);
  });

  test('确认等待期间取消立即返回 false', () async {
    final gate = Completer<bool>();
    ToolConfirmation.handler = (_, __) => gate.future;
    final token = CancellationToken();
    final pending = ToolConfirmation.request('delete_chapter', const {},
        cancellationToken: token);
    token.cancel();
    expect(await pending, isFalse);
    gate.complete(true);
  });

  testWidgets('取消确认弹窗只关闭自身 route，不弹出其上方的对话框', (tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    late BuildContext pageContext;
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigatorKey,
      home: Builder(builder: (context) {
        pageContext = context;
        return const Scaffold(body: Text('page'));
      }),
    ));
    final token = CancellationToken();
    final result = ConfirmDialog.show(
      pageContext,
      title: '确认删除',
      message: 'danger',
      cancellationToken: token,
    );
    await tester.pumpAndSettle();
    expect(find.text('确认删除'), findsOneWidget);

    final top = showDialog<void>(
      context: navigatorKey.currentContext!,
      builder: (_) => const AlertDialog(content: Text('top dialog')),
    );
    await tester.pumpAndSettle();
    token.cancel();
    await tester.pumpAndSettle();

    expect(find.text('top dialog'), findsOneWidget);
    expect(find.text('确认删除'), findsNothing);
    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    await top;
    expect(await result, isFalse);
  });

  test('非破坏性工具不弹确认', () async {
    var called = 0;
    ToolConfirmation.handler = (_, __) async {
      called++;
      return false;
    };
    expect(await ToolConfirmation.request('read_chapter', const {}), isTrue);
    expect(called, 0);
    expect(ToolConfirmation.isDestructive('delete_chapter'), isTrue);
    expect(ToolConfirmation.displayName('delete_chapter'), '删除章节');
  });
}
