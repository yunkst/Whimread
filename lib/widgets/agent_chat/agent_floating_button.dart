import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:novel_app/widgets/agent_chat/agent_chat_launcher_entry.dart';
import '../../core/theme/app_colors.dart';

/// Agent 全局悬浮按钮
///
/// 使用 Stack + Positioned 实现可拖动悬浮按钮，
/// 点击展开聊天对话框。
class AgentFloatingButton extends ConsumerStatefulWidget {
  /// 打开对话时强制使用的场景 ID。
  ///
  /// 挂载在固定场景页面（阅读页/章节列表 = writing）时显式传入，
  /// 不依赖全局 provider 的残留值（如浏览器 Tab 留下的 webview_extract）。
  /// null（默认）= 不干预，沿用全局当前值——供跨 Tab 共享的 Shell
  /// （main.dart 包含书架/浏览器/设置）使用，其场景由 Tab 切换逻辑维护。
  final String? scenarioId;

  /// 是否显示悬浮按钮（false 时不渲染，如阅读页沉浸模式）
  final bool showFloatingButton;

  /// 自定义按钮内容（优先级高于默认 auto_awesome 图标）。
  ///
  /// 由调用方渲染特殊入口（如阅读页的「按标注重写」icon+数量徽标），
  /// 点击行为走 [overrideOnTap]。
  final Widget? overrideChild;

  /// 自定义点击行为（优先级高于默认「打开对话」）。
  ///
  /// null = 默认行为（打开场景为 [scenarioId] 的对话窗口）。
  /// 非空 = 调用此回调（如阅读页启动标注重写 + 切换到 annotation_rewrite 场景）。
  final VoidCallback? overrideOnTap;

  const AgentFloatingButton({
    super.key,
    this.scenarioId,
    this.showFloatingButton = true,
    this.overrideChild,
    this.overrideOnTap,
  });

  @override
  ConsumerState<AgentFloatingButton> createState() =>
      _AgentFloatingButtonState();
}

class _AgentFloatingButtonState extends ConsumerState<AgentFloatingButton> {
  double _x = 16.0;
  double _y = 100.0;
  bool _isDragging = false;
  Offset _dragStart = Offset.zero;
  double _startX = 0;
  double _startY = 0;

  @override
  Widget build(BuildContext context) {
    if (!widget.showFloatingButton) {
      return const SizedBox.shrink();
    }
    final screenSize = MediaQuery.of(context).size;
    final appColors = context.appColors;

    return Stack(
      children: [
        Positioned(
          left: _x,
          bottom: _y,
          child: Tooltip(
            message: widget.overrideOnTap != null ? '打开写作助手' : '打开 AI 助手',
            child: Semantics(
              button: true,
              label: widget.overrideOnTap != null ? '打开写作助手' : '打开 AI 助手',
              onTap: _handleTap,
              excludeSemantics: true,
              child: GestureDetector(
                onPanStart: (details) {
                  _isDragging = true;
                  _dragStart = details.globalPosition;
                  _startX = _x;
                  _startY = _y;
                },
                onPanUpdate: (details) {
                  if (!_isDragging) return;
                  final dx = details.globalPosition.dx - _dragStart.dx;
                  final dy = details.globalPosition.dy - _dragStart.dy;

                  setState(() {
                    _x = (_startX + dx).clamp(0.0, screenSize.width - 56);
                    _y = (_startY - dy).clamp(0.0, screenSize.height - 56);
                  });
                },
                onPanEnd: (details) {
                  final dx = (_x - _startX).abs();
                  final dy = (_y - _startY).abs();

                  if (dx < 5 && dy < 5) {
                    _handleTap();
                  }

                  _isDragging = false;

                  setState(() {
                    if (_x < screenSize.width / 2) {
                      _x = 16.0;
                    } else {
                      _x = screenSize.width - 56;
                    }
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        appColors.agentAccent,
                        appColors.chatButtonPrimary,
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: [
                      BoxShadow(
                        color: appColors.agentAccent.withValues(alpha: 0.3),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Material(
                    color: appColors.ink.withValues(alpha: 0),
                    child: widget.overrideChild ??
                        Icon(
                          Icons.auto_awesome,
                          color: appColors.agentOnBrand,
                          size: 24,
                        ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 点击处理：overrideOnTap 优先，否则打开当前场景对话。
  void _handleTap() {
    final override = widget.overrideOnTap;
    if (override != null) {
      override();
      return;
    }
    _showChatDialog();
  }

  void _showChatDialog() {
    AgentChatLauncherEntry.open(context, scenarioId: widget.scenarioId);
  }
}

/// Agent 悬浮外壳
///
/// 包裹在应用外层，在所有页面之上渲染悬浮按钮。
class AgentFloatingShell extends StatelessWidget {
  final Widget child;

  /// 透传给 [AgentFloatingButton] 的场景 ID（null = 沿用全局当前值）。
  final String? scenarioId;

  /// 是否渲染悬浮按钮（false 用于阅读页沉浸模式等全屏场景）
  final bool showFloatingButton;

  /// 透传给 [AgentFloatingButton] 的自定义内容（null = 默认图标）。
  final Widget? overrideChild;

  /// 透传给 [AgentFloatingButton] 的自定义点击行为（null = 打开对话）。
  final VoidCallback? overrideOnTap;

  const AgentFloatingShell({
    super.key,
    required this.child,
    this.scenarioId,
    this.showFloatingButton = true,
    this.overrideChild,
    this.overrideOnTap,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        if (showFloatingButton)
          AgentFloatingButton(
            scenarioId: scenarioId,
            overrideChild: overrideChild,
            overrideOnTap: overrideOnTap,
          ),
      ],
    );
  }
}
