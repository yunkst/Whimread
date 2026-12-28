/// AgentLoop 回合级错误分型与重试退避
///
/// 承接原 agent_loop.dart 中 `_classifyAgentError` 与 round-level catch 的
/// 重试退避/事件上报片段：错误分类、RetryPolicy 退避计算、RetryEvent 发射、
/// RetrySignals 上报与退避期间取消处理。控制流与日志文案保持不变。
library;

import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/utils/cancellation_token.dart';
import 'package:novel_app/utils/retry_helper.dart'
    show
        NonRetryableHttpException,
        QuotaExhaustedException,
        RetryPolicy,
        RetryableHttpException;

import '../dsl_engine/retry_signals.dart';
import 'agent_event.dart';
import 'agent_loop_config.dart';

/// 不可重试 HTTP 错误 → UI 分型（决定错误条动作）
AgentErrorKind classifyAgentError(NonRetryableHttpException e) {
  if (e is QuotaExhaustedException) return AgentErrorKind.quotaExhausted;
  switch (e.statusCode) {
    case 401:
    case 403:
      return AgentErrorKind.authFailed;
    case 404:
      return AgentErrorKind.modelNotFound;
    default:
      return AgentErrorKind.other;
  }
}

/// 回合级网络重试协调器。
class AgentLoopRetryCoordinator {
  final RetryPolicy _retryPolicy;
  final int _networkRetryPerRound;
  final String _scenarioId;

  AgentLoopRetryCoordinator({
    required AgentLoopConfig config,
    required String scenarioId,
  })  : _retryPolicy = config.retryPolicy,
        _networkRetryPerRound = config.networkRetryPerRound,
        _scenarioId = scenarioId;

  /// 执行一次 round-level 瞬态错误重试的退避与上报。
  ///
  /// 顺序与日志和原 catch 块一致：计算退避 → warn 日志 → emit [RetryEvent]
  /// → [RetrySignals.reportRound]（异常吞掉不影响主流程）→ await delay →
  /// 检查取消。返回 true 表示可继续重试本轮；返回 false 表示退避期间被取消，
  /// 此时已 emit [AgentDoneEvent] 并 clear RetrySignals，调用方应直接结束。
  Future<bool> backoffAndReport({
    required int round,
    required int attempt,
    required Object error,
    required StackTrace stackTrace,
    required int emittedChars,
    required void Function(AgentEvent) emit,
    required CancellationToken? cancellationToken,
  }) async {
    // 统一退避策略（与传输层 withRetry 同一 RetryPolicy）：
    // 含 jitter（防雷鸣群）+ Retry-After 感知（服务端权威指示优先）。
    final retryAfterMs =
        error is RetryableHttpException ? error.retryAfterMs : null;
    final delayMs = _retryPolicy.computeDelayMs(
      attempt: attempt,
      retryAfterMs: retryAfterMs,
      // 4xx（间歇网关 400 实测恢复窗口 10–25s）用秒级退避基准,
      // 与传输层 withRetry 同一策略,避免两层节奏漂移。
      statusCode: error is RetryableHttpException ? error.statusCode : null,
    );
    final delay = Duration(milliseconds: delayMs);
    LoggerService.instance.w(
      'Agent 轮级网络重试 (round=$round, $attempt/$_networkRetryPerRound, '
      '${delay.inMilliseconds}ms, ${error.runtimeType}: $error)',
      category: LogCategory.ai,
      stackTrace: stackTrace.toString(),
      tags: ['agent', 'loop', 'round_retry', _scenarioId],
    );
    // 走事件流 emit RetryEvent：session/projector 据 emittedChars 丢弃
    // 本轮已流出的 partial 文本（不丢的话，重试后的完整输出会与残缺
    // 前缀拼接进 streamingSegments 并落库）。
    emit(RetryEvent(
      attempt: attempt,
      maxAttempts: _networkRetryPerRound,
      delayMs: delayMs,
      errorText: error.toString(),
      emittedChars: emittedChars,
    ));
    // 直接调 RetrySignals 走 UI 横幅(绕开 shouldMainSessionHandleEvent
    // 过滤,子 Agent 重试也能显示 — spec §3.1.1 方案 B)。
    try {
      RetrySignals.instance.reportRound(
        attempt: attempt,
        maxAttempts: _networkRetryPerRound,
        delayMs: delayMs,
        error: error,
      );
    } catch (_) {
      // report 失败不影响重试主流程
    }
    await Future<void>.delayed(delay);
    // 退避期间收到取消 → 优雅结束，不再重试
    if (cancellationToken?.isCancelled == true) {
      LoggerService.instance.i(
        'Agent 重试退避期间被取消 (round=$round, scenario=$_scenarioId)',
        category: LogCategory.ai,
        tags: ['agent', 'loop', 'round_retry', 'cancelled', _scenarioId],
      );
      emit(const AgentDoneEvent());
      RetrySignals.instance.clear();
      return false;
    }
    return true;
  }
}
