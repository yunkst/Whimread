import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/agent_chat_state.dart';
import '../../core/providers/scenario_sessions_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../screens/llm_provider_management_screen.dart';
import '../../services/dsl_engine/retry_signals.dart';
import '../../services/novel_agent/agent_event.dart' show AgentErrorKind;
import 'agent_icons.dart';
import 'model_picker_sheet.dart';

/// 状态条种类
enum AgentStatusKind { error, retry, supplement, running }

/// 单条状态（同一时刻最多 1 条）
@immutable
class AgentStatus {
  final AgentStatusKind kind;
  final String message;
  final String? detail;
  final int? countdownSeconds;
  final VoidCallback? onAction;
  final String? actionLabel;

  /// 次要动作（如错误条上的「重试」）
  final VoidCallback? onSecondaryAction;
  final String? secondaryLabel;

  const AgentStatus(
    this.kind,
    this.message, {
    this.detail,
    this.countdownSeconds,
    this.onAction,
    this.actionLabel,
    this.onSecondaryAction,
    this.secondaryLabel,
  });

  /// 是否挂了主动作按钮（测试/断言辅助：以动作标签是否存在为准）
  bool get hasAction => actionLabel != null && onAction != null;
}

/// 优先级：error > retry > supplement。isLoading 普通态返回 null（靠消息流流式光标）。
///
/// 错误按 [AgentChatState.errorKind] 分型给出修复动作：
/// - authFailed（401/403）→「修改供应商」+「重试」
/// - modelNotFound（404）→「切换模型」+「重试」
/// - quotaExhausted（402）→「更换供应商」+「重试」
/// - notConfigured →「配置 AI 供应商」
/// - other → 仅「重试」（若提供回调）
///
/// 纯函数不依赖 BuildContext，便于单测；回调由组件注入。
AgentStatus? selectStatus(
  AgentChatState chatState,
  RetryState? retry, {
  VoidCallback? onOpenProviders,
  VoidCallback? onPickModel,
  VoidCallback? onRetry,
}) {
  if (chatState.error != null && !chatState.isLoading) {
    final kind = chatState.errorKind;
    final retryAction = onRetry != null
        ? AgentStatus(
            AgentStatusKind.error,
            chatState.error!,
            secondaryLabel: '重试',
            onSecondaryAction: onRetry,
          )
        : null;
    switch (kind) {
      case AgentErrorKind.authFailed:
        return _withErrorActions(
          chatState.error!,
          primaryLabel: '修改供应商',
          onPrimary: onOpenProviders,
          secondaryLabel: '重试',
          onSecondary: onRetry,
        );
      case AgentErrorKind.quotaExhausted:
        return _withErrorActions(
          chatState.error!,
          primaryLabel: '更换供应商',
          onPrimary: onOpenProviders,
          secondaryLabel: '重试',
          onSecondary: onRetry,
        );
      case AgentErrorKind.modelNotFound:
        return _withErrorActions(
          chatState.error!,
          primaryLabel: '切换模型',
          onPrimary: onPickModel,
          secondaryLabel: '重试',
          onSecondary: onRetry,
        );
      case AgentErrorKind.notConfigured:
        return _withErrorActions(
          chatState.error!,
          primaryLabel: '配置 AI 供应商',
          onPrimary: onOpenProviders,
        );
      case AgentErrorKind.other:
      case null:
        return retryAction ??
            AgentStatus(AgentStatusKind.error, chatState.error!);
    }
  }
  if (retry != null) {
    final levelLabel = retry.level == RetryLevel.transport ? '传输层' : '回合层';
    final cat = retry.errorCategory.label;
    final http =
        retry.httpStatusCode != null ? ' · HTTP ${retry.httpStatusCode}' : '';
    return AgentStatus(
      AgentStatusKind.retry,
      '网络重试',
      detail: '$levelLabel · ${retry.attempt}/${retry.maxAttempts} · $cat$http',
      countdownSeconds: (retry.delayMs / 1000).ceil(),
    );
  }
  if (chatState.isLoading && chatState.supplementaryCount > 0) {
    return AgentStatus(
      AgentStatusKind.supplement,
      '已补充 ${chatState.supplementaryCount} 条消息',
      detail: '将在下一轮处理',
    );
  }
  // running 兜底：纯运行态（非重试 / 无补充）——消息流顶部渲染
  // 「正在生成…」+ 停止按钮入口（按钮回调由 AgentStatusStrip.onStop 注入）。
  if (chatState.isLoading) {
    return const AgentStatus(AgentStatusKind.running, '正在生成…');
  }
  return null;
}

AgentStatus _withErrorActions(
  String message, {
  String primaryLabel = '',
  VoidCallback? onPrimary,
  String? secondaryLabel,
  VoidCallback? onSecondary,
}) {
  final hasPrimary = primaryLabel.isNotEmpty && onPrimary != null;
  return AgentStatus(
    AgentStatusKind.error,
    message,
    actionLabel: hasPrimary ? primaryLabel : null,
    onAction: hasPrimary ? onPrimary : null,
    secondaryLabel:
        secondaryLabel != null && onSecondary != null ? secondaryLabel : null,
    onSecondaryAction:
        secondaryLabel != null && onSecondary != null ? onSecondary : null,
  );
}

/// 统一状态条：error/retry/supplement/running 4 选 1，消息流顶部。
/// 自包含 retry 倒计时（订阅 RetrySignals + Timer.periodic）。
/// running/supplement/retry 三种运行态右侧带「停止」按钮（[onStop] 注入），
/// error（非运行态）按错误分型挂修复动作按钮 + 重试。
class AgentStatusStrip extends ConsumerStatefulWidget {
  /// 停止当前生成。运行态（retry/supplement/running）时渲染停止按钮；
  /// null 时不渲染（向后兼容，如纯函数单测）。
  final VoidCallback? onStop;

  /// 重试上次失败的回合（error 态「重试」按钮）。
  final VoidCallback? onRetry;

  const AgentStatusStrip({super.key, this.onStop, this.onRetry});
  @override
  ConsumerState<AgentStatusStrip> createState() => _AgentStatusStripState();
}

class _AgentStatusStripState extends ConsumerState<AgentStatusStrip> {
  Timer? _timer;
  int _countdown = 0;
  int _lastAttempt = -1;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startCountdown(int seconds) {
    _timer?.cancel();
    _countdown = seconds;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() {
        if (_countdown > 0) {
          _countdown--;
        } else {
          t.cancel();
        }
      });
    });
  }

  void _openProviders() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const LlmProviderManagementScreen(),
      ),
    );
  }

  void _pickModel() {
    showAgentModelPickerSheet(context);
  }

  @override
  Widget build(BuildContext context) {
    final chatState = ref.watch(currentChatStateProvider);
    final retry = RetrySignals.instance.notifier.value;
    final status = selectStatus(
      chatState,
      retry,
      onOpenProviders: _openProviders,
      onPickModel: _pickModel,
      onRetry: widget.onRetry,
    );

    if (status?.kind == AgentStatusKind.retry) {
      final attempt = retry!.attempt;
      if (attempt != _lastAttempt) {
        _lastAttempt = attempt;
        _startCountdown(status!.countdownSeconds ?? 0);
      }
    } else {
      _timer?.cancel();
      _countdown = 0;
      _lastAttempt = -1;
    }

    if (status == null) return const SizedBox.shrink();

    final colors = context.appColors;
    final isError = status.kind == AgentStatusKind.error;
    final accent = isError ? colors.error : colors.chatButtonPrimary;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: accent.withValues(alpha: isError ? 0.08 : 0.14),
        // 左侧 accent 条用 border 实现（borderRadius 与 uniform color 才合法）
        border: Border(
          left: BorderSide(width: 3, color: accent),
        ),
      ),
      child: Row(
        children: [
          if (status.kind == AgentStatusKind.retry ||
              status.kind == AgentStatusKind.running)
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation(accent),
              ),
            )
          else
            Icon(isError ? Icons.error_outline : Icons.edit_note,
                size: 16, color: accent),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(status.message,
                    style: TextStyle(fontSize: 11.5, color: colors.ink),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
                if (status.detail != null) ...[
                  const SizedBox(height: 1),
                  Text(status.detail!,
                      style: TextStyle(
                          fontSize: 10.5,
                          color: colors.chatHintText,
                          fontFamily: 'JetBrainsMono'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ],
              ],
            ),
          ),
          // 错误态修复动作（与「停止」互斥：error 态不该有停止按钮）
          if (isError &&
              status.actionLabel != null &&
              status.onAction != null) ...[
            const SizedBox(width: 8),
            _StripButton(
              label: status.actionLabel!,
              color: colors.chatButtonPrimary,
              filled: true,
              onTap: status.onAction!,
            ),
          ],
          if (isError &&
              status.secondaryLabel != null &&
              status.onSecondaryAction != null) ...[
            const SizedBox(width: 6),
            _StripButton(
              label: status.secondaryLabel!,
              color: colors.inkSoft,
              filled: false,
              onTap: status.onSecondaryAction!,
            ),
          ],
          if (status.kind == AgentStatusKind.retry && _countdown > 0)
            Text('${_countdown}s',
                style: TextStyle(
                    fontSize: 11,
                    color: accent,
                    fontWeight: FontWeight.w500,
                    fontFamily: 'JetBrainsMono')),
          if (widget.onStop != null &&
              status.kind != AgentStatusKind.error) ...[
            const SizedBox(width: 8),
            Tooltip(
              message: '停止生成',
              child: Semantics(
                button: true,
                label: '停止生成',
                onTap: widget.onStop,
                excludeSemantics: true,
                child: GestureDetector(
                  onTap: widget.onStop,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: colors.error.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(AgentIcons.stop, size: 11, color: colors.error),
                          const SizedBox(width: 3),
                          Text('停止',
                              style: TextStyle(
                                  fontSize: 10.5,
                                  color: colors.error,
                                  fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StripButton extends StatelessWidget {
  final String label;
  final Color color;
  final bool filled;
  final VoidCallback onTap;

  const _StripButton({
    required this.label,
    required this.color,
    required this.filled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: filled ? color : colors.ink.withValues(alpha: 0),
              border: filled
                  ? null
                  : Border.all(color: color.withValues(alpha: 0.6)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                color: filled ? colors.onSemantic : color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
