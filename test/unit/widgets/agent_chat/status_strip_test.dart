import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/providers/agent_chat_state.dart';
import 'package:novel_app/core/providers/scenario_sessions_provider.dart';
import 'package:novel_app/services/novel_agent/agent_event.dart';
import 'package:novel_app/services/novel_agent/agent_scenario.dart';
import 'package:novel_app/services/dsl_engine/retry_signals.dart';
import 'package:novel_app/widgets/agent_chat/agent_status_strip.dart';

const _retry = RetryState(
  level: RetryLevel.transport,
  attempt: 2,
  maxAttempts: 8,
  delayMs: 7000,
  errorCategory: RetryErrorCategory.rateLimited,
  httpStatusCode: 429,
);

void main() {
  test('idle（无 error/retry/supplement）-> null', () {
    expect(selectStatus(const AgentChatState(), null), isNull);
  });

  test('error 且 !isLoading -> error', () {
    final s = selectStatus(const AgentChatState(error: 'boom'), null);
    expect(s?.kind, AgentStatusKind.error);
    expect(s?.message, 'boom');
  });

  test('普通 error：无回调时不带动作按钮', () {
    final s = selectStatus(const AgentChatState(error: 'boom'), null);
    expect(s?.hasAction, isFalse);
  });

  test('普通 error + onRetry -> 只有「重试」次要动作', () {
    var retried = false;
    final s = selectStatus(
      const AgentChatState(error: 'boom'),
      null,
      onRetry: () => retried = true,
    );
    expect(s?.hasAction, isFalse);
    expect(s?.secondaryLabel, '重试');
    s?.onSecondaryAction?.call();
    expect(retried, isTrue);
  });

  test('authFailed → 主「修改供应商」+ 次「重试」', () {
    var open = 0;
    var retry = 0;
    final s = selectStatus(
      const AgentChatState(
        error: 'API Key 无效',
        errorKind: AgentErrorKind.authFailed,
      ),
      null,
      onOpenProviders: () => open++,
      onRetry: () => retry++,
    );
    expect(s?.kind, AgentStatusKind.error);
    expect(s?.actionLabel, '修改供应商');
    expect(s?.secondaryLabel, '重试');
    s?.onAction?.call();
    s?.onSecondaryAction?.call();
    expect(open, 1);
    expect(retry, 1);
  });

  test('quotaExhausted → 主「更换供应商」+ 次「重试」', () {
    final s = selectStatus(
      const AgentChatState(
        error: '余额不足',
        errorKind: AgentErrorKind.quotaExhausted,
      ),
      null,
      onOpenProviders: () {},
      onRetry: () {},
    );
    expect(s?.actionLabel, '更换供应商');
    expect(s?.secondaryLabel, '重试');
  });

  test('modelNotFound → 主「切换模型」+ 次「重试」', () {
    var pick = 0;
    final s = selectStatus(
      const AgentChatState(
        error: '没有该模型',
        errorKind: AgentErrorKind.modelNotFound,
      ),
      null,
      onPickModel: () => pick++,
      onRetry: () {},
    );
    expect(s?.actionLabel, '切换模型');
    expect(s?.secondaryLabel, '重试');
    s?.onAction?.call();
    expect(pick, 1);
  });

  test('notConfigured → 主「配置 AI 供应商」，不挂重试', () {
    final s = selectStatus(
      const AgentChatState(
        error: '尚未配置 AI 供应商',
        errorKind: AgentErrorKind.notConfigured,
      ),
      null,
      onOpenProviders: () {},
      onRetry: () {},
    );
    expect(s?.actionLabel, '配置 AI 供应商');
    expect(s?.secondaryLabel, isNull);
  });

  test('分型动作未传回调 → 安全降级：无动作按钮', () {
    final s = selectStatus(
      const AgentChatState(
        error: 'API Key 无效',
        errorKind: AgentErrorKind.authFailed,
      ),
      null,
    );
    expect(s?.hasAction, isFalse);
    expect(s?.onAction, isNull);
    expect(s?.secondaryLabel, isNull);
  });

  test('error 且 isLoading -> 不返 error（让位 retry/running）', () {
    final s = selectStatus(
        const AgentChatState(error: 'boom', isLoading: true), null);
    expect(s?.kind, isNot(AgentStatusKind.error));
  });

  test('retry 非 null -> retry，含 attempt/maxAttempts + 类别 + HTTP', () {
    final s = selectStatus(const AgentChatState(), _retry);
    expect(s?.kind, AgentStatusKind.retry);
    expect(s?.detail, contains('2/8'));
    expect(s?.detail, contains('限流'));
    expect(s?.detail, contains('HTTP 429'));
    expect(s?.countdownSeconds, 7);
  });

  test('isLoading + supplementaryCount>0 + 无 retry -> supplement', () {
    final s = selectStatus(
        const AgentChatState(isLoading: true, supplementaryCount: 3), null);
    expect(s?.kind, AgentStatusKind.supplement);
    expect(s?.message, contains('3'));
  });

  test('error 压 retry（同时存在 -> error）', () {
    final s = selectStatus(const AgentChatState(error: 'boom'), _retry);
    expect(s?.kind, AgentStatusKind.error);
  });

  test('retry 压 supplement', () {
    final s = selectStatus(
        const AgentChatState(isLoading: true, supplementaryCount: 3), _retry);
    expect(s?.kind, AgentStatusKind.retry);
  });

  test('retry round 层 -> detail 标「回合层」', () {
    final r = RetryState(
      level: RetryLevel.round,
      attempt: 1,
      maxAttempts: 3,
      delayMs: 2000,
      errorCategory: RetryErrorCategory.serverError,
      httpStatusCode: 502,
    );
    final s = selectStatus(const AgentChatState(), r);
    expect(s?.detail, contains('回合层'));
  });

  // ---- running 兜底态（停止按钮入口）----

  test('isLoading 无 supplement 无 retry -> running', () {
    final s = selectStatus(const AgentChatState(isLoading: true), null);
    expect(s?.kind, AgentStatusKind.running);
    expect(s?.message, '正在生成…');
  });

  test('retry 压 running（isLoading=true + retry -> retry 非 running）', () {
    final s = selectStatus(const AgentChatState(isLoading: true), _retry);
    expect(s?.kind, AgentStatusKind.retry);
  });

  test('supplement 压 running（isLoading + supplementaryCount>0 -> supplement）',
      () {
    final s = selectStatus(
        const AgentChatState(isLoading: true, supplementaryCount: 1), null);
    expect(s?.kind, AgentStatusKind.supplement);
  });

  // ---- widget：停止按钮渲染与点击 ----

  testWidgets('running 态渲染「停止」按钮且点击触发 onStop', (tester) async {
    var stopped = false;
    await tester.pumpWidget(
        _wrapRunning(AgentStatusStrip(onStop: () => stopped = true)));
    await tester.pump(); // running 态用 CircularProgressIndicator，pumpAndSettle 永不收敛
    expect(find.text('正在生成…'), findsOneWidget);
    expect(find.text('停止'), findsOneWidget);
    await tester.tap(find.text('停止'));
    await tester.pump();
    expect(stopped, isTrue);
  });

  testWidgets('onStop 为 null 时不渲染停止按钮（向后兼容）', (tester) async {
    await tester.pumpWidget(_wrapRunning(const AgentStatusStrip()));
    await tester.pump();
    expect(find.text('正在生成…'), findsOneWidget);
    expect(find.text('停止'), findsNothing);
  });
}

Widget _wrapRunning(Widget child, {bool isLoading = true}) => MaterialApp(
      home: Scaffold(
        body: ProviderScope(
          overrides: [
            currentChatStateProvider.overrideWith((ref) => AgentChatState(
                  scenarioId: ScenarioIds.writing,
                  scenarioDisplayName: '小说写作助手',
                  isLoading: isLoading,
                )),
          ],
          child: child,
        ),
      ),
    );
