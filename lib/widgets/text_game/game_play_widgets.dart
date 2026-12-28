/// 文字游戏游玩页 — 输入区、运行状态条、错误横幅、菜单与 GM 幕后块
///
/// 从 `text_game_play_screen.dart` 拆出的展示组件，保持原有布局与文案。
library;

import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';

/// 回合级错误横幅（error 由控制器从 chatState 同步，新回合开始自动清除）
class GamePlayErrorBanner extends StatelessWidget {
  final String error;

  const GamePlayErrorBanner({super.key, required this.error});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      color: theme.colorScheme.errorContainer,
      child: Row(
        children: [
          Icon(Icons.error_outline,
              size: 16, color: theme.colorScheme.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              error,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 运行状态条（推进中 / 停止）
class GamePlayRunningStrip extends StatelessWidget {
  final VoidCallback onCancel;

  const GamePlayRunningStrip({super.key, required this.onCancel});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      child: Row(
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text('剧情推进中',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.outline)),
          ),
          const _EllipsisDots(),
          TextButton(
            onPressed: onCancel,
            child: const Text('停止'),
          ),
        ],
      ),
    );
  }
}

/// 底部输入区（可选手动生图按钮 + 输入框 + 发送）
class GamePlayComposer extends StatelessWidget {
  final TextEditingController inputController;
  final FocusNode focusNode;
  final bool manualImage;
  final bool agentRunning;
  final ValueChanged<String> onSend;

  const GamePlayComposer({
    super.key,
    required this.inputController,
    required this.focusNode,
    required this.manualImage,
    required this.agentRunning,
    required this.onSend,
  });

  void _submit(String text) {
    if (text.trim().isEmpty) return;
    inputController.clear();
    onSend(text);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          top: BorderSide(color: theme.dividerColor.withValues(alpha: 0.4)),
        ),
      ),
      child: Row(
        children: [
          if (manualImage)
            IconButton(
              tooltip: '生成当前场景插图',
              onPressed:
                  agentRunning ? null : () => onSend('生成当前场景的插图（只生成插图，不要推进剧情）'),
              icon: const Icon(Icons.palette_outlined),
            ),
          Expanded(
            child: TextField(
              controller: inputController,
              focusNode: focusNode,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.send,
              onSubmitted: _submit,
              decoration: const InputDecoration(
                hintText: '描述你的行动或台词…',
                border: InputBorder.none,
                isDense: true,
              ),
            ),
          ),
          IconButton(
            tooltip: '发送',
            onPressed: () => _submit(inputController.text),
            icon: Icon(
              Icons.send_rounded,
              color: theme.colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

/// 右上角「更多」菜单（AI 模型选择 / 重新开始 / 删除游戏）
class GamePlayOverflowMenu extends StatelessWidget {
  final bool isEmptyGame;
  final VoidCallback onShowModelPicker;
  final VoidCallback onRestart;
  final VoidCallback onDelete;

  const GamePlayOverflowMenu({
    super.key,
    required this.isEmptyGame,
    required this.onShowModelPicker,
    required this.onRestart,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: '更多',
      onSelected: (value) {
        if (value == 'model_picker') {
          // LLM 由服务端托管、Key 不落客户端，「配置」无从谈起；
          // 这个入口就是选模型（全局单值，对所有 Agent 场景生效）
          onShowModelPicker();
        } else if (value == 'restart') {
          onRestart();
        } else if (value == 'delete') {
          onDelete();
        }
      },
      // 从未开始的新游戏没有可重开的剧情，不显示该项
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'model_picker', child: Text('AI 模型选择')),
        if (!isEmptyGame)
          const PopupMenuItem(value: 'restart', child: Text('重新开始')),
        const PopupMenuItem(value: 'delete', child: Text('删除游戏')),
      ],
    );
  }
}

/// 动态省略号（三点依次明灭，配合"剧情推进中"的推进感）
class _EllipsisDots extends StatefulWidget {
  const _EllipsisDots();

  @override
  State<_EllipsisDots> createState() => _EllipsisDotsState();
}

class _EllipsisDotsState extends State<_EllipsisDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: AppMotion.layer * 3 + AppMotion.fast,
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.outline;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 3; i++)
          FadeTransition(
            opacity: Tween<double>(begin: 0.25, end: 1).animate(
              CurvedAnimation(
                parent: _ctrl,
                curve: Interval(i * 0.28, (i * 0.28 + 0.45).clamp(0.0, 1.0)),
              ),
            ),
            child: Container(
              width: 4,
              height: 4,
              margin: const EdgeInsets.only(left: 3),
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          ),
      ],
    );
  }
}

/// GM 幕后块（"GM 思考"开关开启时渲染）：思维链实时文本 + 当前幕后动作。
/// 仅实时过程展示——思维链不落库，回合结束/动作开始即清空，历史不可回看。
class GmBehindTheScenesView extends StatelessWidget {
  final String thinking;
  final String? action;

  const GmBehindTheScenesView({
    super.key,
    required this.thinking,
    required this.action,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.psychology,
                  size: 14, color: theme.colorScheme.outline),
              const SizedBox(width: 6),
              Text('GM 幕后',
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: theme.colorScheme.outline)),
            ],
          ),
          if (thinking.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 140),
                // reverse 滚动让最新思考保持可见
                child: SingleChildScrollView(
                  reverse: true,
                  child: Text(
                    thinking,
                    style: theme.textTheme.bodySmall?.copyWith(
                      height: 1.5,
                      fontStyle: FontStyle.italic,
                      color: theme.colorScheme.outline,
                    ),
                  ),
                ),
              ),
            ),
          if (action != null && action!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                action!,
                style: theme.textTheme.labelMedium
                    ?.copyWith(color: theme.colorScheme.outline),
              ),
            ),
        ],
      ),
    );
  }
}
