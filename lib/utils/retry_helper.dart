/// 通用指数退避重试工具
///
/// 设计目标：
/// - 仅用于阻塞调用（[Future<T>]）；流式重试由调用方控制握手阶段后 [yield*]
/// - 默认重试所有 HTTP 错误（网络/超时/4xx/5xx）；非 HTTP 的 Dart 逻辑异常不重试
/// - 退避：initialDelay * multiplier^(attempt-1)，clamp 到 maxDelay
/// - 抖动：±jitterFactor（默认 25%），避免雷鸣群
///
/// 用法：
/// ```dart
/// final body = await withRetry(
///   () => client.postJson(url, headers, body),
///   config: const RetryConfig(maxAttempts: 3),
///   label: 'llm_post',
/// );
/// ```
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../services/logger_service.dart';

/// HTTP 错误统一走 [RetryableHttpException]
///
/// 4xx/5xx 中可自愈的（429 限流 / 408 超时 / 5xx 服务端错误）统一抛
/// [RetryableHttpException]，[RetryConfig.defaultShouldRetry] 重试。
/// 明确不可重试的客户端错误（401/403 Key 无效、404 模型或地址错误、402
/// 余额不足、400 请求格式错误）抛 [NonRetryableHttpException]：重试不会
/// 自愈，白白消耗预算与时间，应立即让用户看到并给出修复入口。
class RetryableHttpException implements Exception {
  final int statusCode;
  final String body;
  final String url;

  /// 服务端 Retry-After 头解析后的毫秒数；null 表示服务端未提供。
  ///
  /// [withRetry] 优先使用此值（clamp 到 [RetryConfig.maxDelay]），
  /// 否则走指数退避。
  final int? retryAfterMs;

  /// [retryAfterMs] 为可选命名参数：旧式 `RetryableHttpException(503, '', '')`
  /// 三参调用仍合法且保持 const 构造。
  const RetryableHttpException(
    this.statusCode,
    this.body,
    this.url, {
    this.retryAfterMs,
  });

  @override
  String toString() => 'RetryableHttpException(status=$statusCode, url=$url'
      '${retryAfterMs != null ? ', retryAfter=${retryAfterMs}ms' : ''})';
}

/// 不可重试的 HTTP 客户端错误（401/402/403/404/400 等）。
///
/// 不继承 [RetryableHttpException]：传输层 [withRetry] 与回合层
/// [isTransientNetworkError] 天然不重试。错误在 AgentLoop / UI 层被分型：
/// - 401 / 403 → 引导用户修改供应商（API Key 无效）
/// - 404 → 引导用户切换模型（模型或端点不存在）
/// - 402 → 引导用户检查供应商余额（quota 不足）
class NonRetryableHttpException implements Exception {
  final int statusCode;
  final String body;
  final String url;

  const NonRetryableHttpException(this.statusCode, this.body, this.url);

  @override
  String toString() =>
      'NonRetryableHttpException(status=$statusCode, url=$url)';
}

/// 兼容别名：旧代码/测试引用的 [QuotaExhaustedException]（HTTP 402 余额耗尽）。
///
/// 直连供应商模式下它只是 [NonRetryableHttpException] 的一个构造场景，
/// 保留类型名避免破坏既有引用；产物状态码固定 402。
class QuotaExhaustedException extends NonRetryableHttpException {
  const QuotaExhaustedException(String body, String url)
      : super(402, body, url);

  @override
  String toString() => '当前 AI 供应商余额不足，请充值或更换供应商';
}

/// 重试策略
class RetryConfig {
  /// 总尝试次数（含首次）。默认 8。
  ///
  /// 移动端折中：ci-code-reviewer 用 20 次硬刚，移动端用户体感差；
  /// 8 次 + 60s cap 最坏 ~123s，足够覆盖 LLM 限流恢复。
  final int maxAttempts;

  /// 首次重试前的等待。默认 500ms。
  final Duration initialDelay;

  /// 单次退避上限。默认 60s。
  final Duration maxDelay;

  /// 退避倍数。默认 2.0（500ms → 1s → 2s ...）。
  final double multiplier;

  /// 抖动比例 0..1，默认 0.25（±25%）。
  final double jitterFactor;

  /// 自定义重试判定。为 null 时用 [defaultShouldRetry]。
  final bool Function(Object error)? shouldRetry;

  const RetryConfig({
    this.maxAttempts = 8,
    this.initialDelay = const Duration(milliseconds: 500),
    this.maxDelay = const Duration(seconds: 60),
    this.multiplier = 2.0,
    this.jitterFactor = 0.25,
    this.shouldRetry,
  });

  /// 默认重试判定：瞬态网络错误（网络断开 / 超时 / 可重试 HTTP）重试，
  /// 逻辑错误与不可重试 HTTP 错误（401/402/403/404 等 [NonRetryableHttpException]）
  /// 不重试。
  static bool defaultShouldRetry(Object error) {
    if (error is SocketException) return true;
    if (error is HandshakeException) return true;
    if (error is TimeoutException) return true;
    if (error is RetryableHttpException) return true;
    return false;
  }
}

final _rand = Random();

/// 统一退避策略 — 合并传输层原有的指数退避 + jitter + Retry-After 感知。
///
/// 供 [withRetry] 传输层与 [AgentLoop] 回合层共同使用，避免两套退避算法
/// 漂移。值类型，不可变，随机数每次调用时从注入的 [random] 读取。
///
/// [maxDelay] 单次退避上限，默认 60s。
/// [initialDelay] 首次重试前等待，默认 500ms。
/// [multiplier] 退避倍数，默认 2.0。
/// [jitterFactor] 抖动比例 0..1，默认 0.25（±25%），防雷鸣群。
class RetryPolicy {
  final Duration maxDelay;
  final Duration initialDelay;

  /// 4xx 客户端错误（400–499，排除 429/408）的退避基准。默认 2s。
  ///
  /// 实测（2026-10-05 反馈 #15）：上游网关间歇 400 的恢复窗口在 10–25s，
  /// 默认 500ms 起步的退避在流式 3 次预算内 ~3.5s 就烧完，ride 不过去。
  /// 4xx 一律秒级起步；429 例外（走服务端 Retry-After 权威指示），
  /// 408 例外（本身就是超时语义，保持普通节奏）。
  final Duration initialDelay4xx;

  final double multiplier;
  final double jitterFactor;
  final Random? random;

  const RetryPolicy({
    this.maxDelay = const Duration(seconds: 60),
    this.initialDelay = const Duration(milliseconds: 500),
    this.initialDelay4xx = const Duration(seconds: 2),
    this.multiplier = 2.0,
    this.jitterFactor = 0.25,
    this.random,
  });

  /// 计算本次重试的退避延迟（毫秒）。
  ///
  /// [attempt] 1-based（第 1 次为首次失败、即将第一次重试）。
  /// [retryAfterMs] 可选：服务端 Retry-After 指示，优先于指数退避；
  ///   0 或 null 回退指数退避。
  /// [statusCode] 可选：HTTP 状态码。4xx（非 429/408）用 [initialDelay4xx]
  ///   作指数基准——确定性 4xx 重试本就是自愈性质的对冲，多等无妨；
  ///   5xx 与网络错误维持 [initialDelay] 的常规节奏。
  int computeDelayMs({
    required int attempt,
    int? retryAfterMs,
    int? statusCode,
  }) {
    // 服务端 Retry-After 优先（权威指示）。clamp 到 maxDelay 防恶意大值。
    // 0 视为无指导意义，回退指数退避（防雷鸣群）。
    if (retryAfterMs != null && retryAfterMs > 0) {
      return retryAfterMs.clamp(0, maxDelay.inMilliseconds).toInt();
    }
    final use4xxBase = statusCode != null &&
        statusCode >= 400 &&
        statusCode < 500 &&
        statusCode != 429 &&
        statusCode != 408;
    final base = use4xxBase ? initialDelay4xx : initialDelay;
    // 否则指数退避 + 抖动
    final rng = random ?? _rand;
    final raw = base.inMilliseconds * pow(multiplier, attempt - 1);
    final capped = raw.clamp(0, maxDelay.inMilliseconds).toInt();
    final jitterRange = (capped * jitterFactor).toInt();
    final jitter =
        jitterRange == 0 ? 0 : rng.nextInt(2 * jitterRange) - jitterRange;
    return (capped + jitter).clamp(0, maxDelay.inMilliseconds).toInt();
  }
}

/// LLM 重试预算 — 集中管理传输层/回合层的 maxAttempts。
///
/// 替代散落在 [RetryConfig] 默认值、[IoLlmHttpClient] 内联构造、
/// [AgentLoopConfig] 默认值三处的硬编码数字，单一真理源。
class LlmRetryBudget {
  /// 传输层阻塞调用（postJson）最大尝试次数，默认 8
  final int transportBlockingMaxAttempts;

  /// 传输层流式握手（postJsonStream）最大尝试次数，默认 3
  final int transportStreamMaxAttempts;

  /// 回合层网络错误重试最大次数，默认 2
  final int roundNetworkRetryPerRound;

  const LlmRetryBudget({
    this.transportBlockingMaxAttempts = 8,
    this.transportStreamMaxAttempts = 3,
    this.roundNetworkRetryPerRound = 2,
  });

  /// 快捷构造：严格模式（少重试，快速失败）
  const LlmRetryBudget.strict()
    : transportBlockingMaxAttempts = 3,
      transportStreamMaxAttempts = 2,
      roundNetworkRetryPerRound = 1;
}

/// 用 [config] 包裹 [fn] 的执行，失败时按指数退避 + 抖动重试
///
/// [label] 仅用于日志标签（方便排查是哪个调用在重试）。
/// [onRetry] 可选回调：每次重试前触发，参数为 `(attempt, maxAttempts,
/// delayMs, error)`，可用于驱动 LLM 重试 UI 横幅等场景。默认 null，
/// 不传则完全向后兼容（旧调用点零行为变化）。回调抛出的异常会被吞掉，
/// 不影响重试主流程。
/// 最终失败时抛出**最后一次**的异常（不会用 RetryableHttpException 包它）。
Future<T> withRetry<T>(
  Future<T> Function() fn, {
  RetryConfig config = const RetryConfig(),
  String label = 'retry',
  void Function(int attempt, int maxAttempts, int delayMs, Object error)?
      onRetry,
}) async {
  final should = config.shouldRetry ?? RetryConfig.defaultShouldRetry;
  Object? lastError;
  for (var attempt = 1; attempt <= config.maxAttempts; attempt++) {
    try {
      return await fn();
    } catch (e) {
      lastError = e;
      if (attempt >= config.maxAttempts || !should(e)) {
        rethrow;
      }
      final delayMs = _computeDelayMs(
        attempt: attempt,
        config: config,
        retryAfterMs: e is RetryableHttpException ? e.retryAfterMs : null,
        statusCode: e is RetryableHttpException ? e.statusCode : null,
      );
      LoggerService.instance.w(
        '$label 第 $attempt 次失败 (${e.runtimeType}: $e)，'
        '${delayMs}ms 后重试',
        category: LogCategory.network,
        tags: ['retry', label],
      );
      // 通知调用方（用于 LLM 重试 UI 横幅等场景）；null 时不调用，
      // 完全向后兼容。回调抛错被吞掉，不影响重试主流程。
      if (onRetry != null) {
        try {
          onRetry(attempt, config.maxAttempts, delayMs, e);
        } catch (_) {
          // onRetry 异常被吞掉，不影响重试主流程
        }
      }
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    }
  }
  // 理论上 for 循环总会 return 或 rethrow，到这里是兜底
  throw lastError ?? StateError('withRetry 未执行任何 attempt');
}

int _computeDelayMs({
  required int attempt,
  required RetryConfig config,
  int? retryAfterMs,
  int? statusCode,
}) {
  return RetryPolicy(
    maxDelay: config.maxDelay,
    initialDelay: config.initialDelay,
    multiplier: config.multiplier,
    jitterFactor: config.jitterFactor,
  ).computeDelayMs(attempt: attempt, retryAfterMs: retryAfterMs, statusCode: statusCode);
}

/// 解析 HTTP Retry-After 头。返回毫秒数；失败返回 null。
///
/// 支持两种格式（RFC 7231 §7.1.3）：
/// - 整数秒：`Retry-After: 120` → 120000ms
/// - HTTP-date：`Retry-After: Wed, 21 Oct 2026 07:28:00 GMT` → 与 now 的差值
///
/// 解析失败/格式异常返回 null（调用方走指数退避），
/// 绝不抛异常——Retry-After 解析不能影响重试主流程。
int? parseRetryAfterMs(String? headerValue) {
  if (headerValue == null || headerValue.isEmpty) return null;
  final trimmed = headerValue.trim();
  // 整数秒
  final seconds = int.tryParse(trimmed);
  if (seconds != null) return seconds * 1000;
  // HTTP-date（dart:io HttpDate 同步解析）
  try {
    final dt = HttpDate.parse(trimmed);
    final diff = dt.difference(DateTime.now());
    return diff.isNegative ? 0 : diff.inMilliseconds;
  } catch (_) {
    return null;
  }
}

/// 判定异常是否是「瞬态网络错误」——值得重试。
///
/// 单一真理源：传输层 [RetryConfig.defaultShouldRetry]、回合层 AgentLoop
/// 重试判定、UI 分类 [categorizeRetryError] 三处的判定表都应基于此函数，
/// 避免同一套异常类型表散落多处导致漂移。
///
/// - [SocketException] / [HandshakeException] → TCP/TLS 层断开
/// - [TimeoutException] → 超时
/// - [RetryableHttpException] → 可自愈 HTTP（429 限流 / 408 / 5xx / 400）
/// - [NonRetryableHttpException]（401/402/403/404 等）→ false：重试无意义。
/// - 其他（FormatException / StateError 等）→ false（逻辑错误不应重试）
bool isTransientNetworkError(Object e) {
  if (e is SocketException) return true;
  if (e is HandshakeException) return true;
  if (e is TimeoutException) return true;
  if (e is RetryableHttpException) return true;
  return false;
}
