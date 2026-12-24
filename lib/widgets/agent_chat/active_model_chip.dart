/// Agent Chat 顶栏的「当前供应商 · 模型」紧凑 chip
///
/// - 已配置供应商 → 显示「供应商名 · 模型名」+ 健康小圆点（绿/红/灰）
/// - 未配置 → 显示「未配置 AI ›」，点击进入供应商管理
/// - 点击 → [showAgentModelPickerSheet] 打开模型选择抽屉
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/llm_providers_provider.dart';
import '../../core/providers/scenario_sessions_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../services/novel_agent/agent_event.dart' show AgentErrorKind;
import '../../screens/llm_provider_management_screen.dart';
import 'model_picker_sheet.dart';

class ActiveModelChip extends ConsumerWidget {
  const ActiveModelChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(llmProvidersProvider);
    final colors = context.appColors;
    final active = state.active;

    if (active == null) {
      return InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => const LlmProviderManagementScreen(),
          ),
        ),
        borderRadius: BorderRadius.circular(999),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: colors.error.withValues(alpha: 0.5)),
              color: colors.error.withValues(alpha: 0.08),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline, size: 12, color: colors.error),
                const SizedBox(width: 4),
                Text(
                  '未配置 AI ›',
                  style: TextStyle(
                    fontSize: 11,
                    color: colors.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // 健康圆点：最近一次对话错误分型决定（auth/quota → 红；其余正常 → 绿）
    final chatState = ref.watch(currentChatStateProvider);
    final errorKind = chatState.errorKind;
    final hasConfigError = errorKind == AgentErrorKind.authFailed ||
        errorKind == AgentErrorKind.quotaExhausted ||
        errorKind == AgentErrorKind.notConfigured;
    final dotColor = hasConfigError ? colors.error : colors.success;
    final label =
        active.model.isEmpty ? active.name : '${active.name} · ${active.model}';

    return InkWell(
      onTap: () => showAgentModelPickerSheet(context),
      borderRadius: BorderRadius.circular(999),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: colors.divider),
            color: colors.paper,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration:
                    BoxDecoration(color: dotColor, shape: BoxShape.circle),
              ),
              const SizedBox(width: 5),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 140),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    color: colors.inkSoft,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.expand_more, size: 13, color: colors.inkSoft),
            ],
          ),
        ),
      ),
    );
  }
}
