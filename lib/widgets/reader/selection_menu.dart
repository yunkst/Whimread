/// 划词胶囊菜单（UI 2.0 P2 · design/ui-redesign-v4 05 节 selbar）
///
/// 长按选句后悬于选区上方的深色胶囊：复制 / 划线 / 想法 / 问 AI / 改写。
/// 「问 AI」琥珀色（设计语义：琥珀即 AI）。水平中心对齐落点并夹取在
/// 屏内，180ms Cubic(.2,0,0,1) 出现（--dur-2 档）。
library;

import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';

class SelectionMenuHandle {
  final VoidCallback _dismiss;
  bool _removed = false;

  SelectionMenuHandle(this._dismiss);

  /// 关闭菜单（幂等）
  void dismiss() {
    if (_removed) return;
    _removed = true;
    _dismiss();
  }
}

/// 在 [anchor]（长按落点的全局坐标）上方弹出选句菜单。
///
/// 菜单项被点击时自动关闭并触发对应回调；调用方也可用返回的
/// [SelectionMenuHandle] 主动关闭（清选区、翻页、切章时）。
SelectionMenuHandle showSelectionMenu({
  required BuildContext context,
  required Offset anchor,
  required VoidCallback onCopy,
  required VoidCallback onHighlight,
  required VoidCallback onNote,
  required VoidCallback onAskAI,
  required VoidCallback onRewrite,

  /// 点菜单外任意处（设计稿：此时一并清选区）
  VoidCallback? onOutsideTap,
}) {
  late final OverlayEntry entry;
  final handle = SelectionMenuHandle(() {
    if (entry.mounted) entry.remove();
  });

  void item(VoidCallback action) {
    handle.dismiss();
    action();
  }

  entry = OverlayEntry(
    builder: (overlayContext) {
      final double screenW = MediaQuery.sizeOf(overlayContext).width;
      // 水平中心对齐落点并夹取屏内（半宽 ~150 + 边距 8）
      final double centerX = anchor.dx
          .clamp(158.0, (screenW - 158.0).clamp(158.0, double.infinity));
      final double top = (anchor.dy - 64.0).clamp(
        MediaQuery.paddingOf(overlayContext).top + 8,
        double.infinity,
      );
      // 全屏屏障与菜单同属一个 OverlayEntry；菜单坐标由 Stack 内的
      // Positioned 决定。不能在外层 Positioned 内再返回 Positioned.fill，
      // 否则两个 StackParentData 竞争（debug 断言 / release 布局异常）。
      return Positioned.fill(
        child: _MenuCapsule(
          left: centerX - 150,
          top: top,
          onCopy: () => item(onCopy),
          onHighlight: () => item(onHighlight),
          onNote: () => item(onNote),
          onAskAI: () => item(onAskAI),
          onRewrite: () => item(onRewrite),
          onBarrierTap: () {
            handle.dismiss();
            onOutsideTap?.call();
          },
        ),
      );
    },
  );
  Overlay.of(context, rootOverlay: true).insert(entry);
  return handle;
}

class _MenuCapsule extends StatefulWidget {
  final double left;
  final double top;
  final VoidCallback onCopy;
  final VoidCallback onHighlight;
  final VoidCallback onNote;
  final VoidCallback onAskAI;
  final VoidCallback onRewrite;
  final VoidCallback onBarrierTap;

  const _MenuCapsule({
    required this.left,
    required this.top,
    required this.onCopy,
    required this.onHighlight,
    required this.onNote,
    required this.onAskAI,
    required this.onRewrite,
    required this.onBarrierTap,
  });

  @override
  State<_MenuCapsule> createState() => _MenuCapsuleState();
}

class _MenuCapsuleState extends State<_MenuCapsule>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: AppMotion.fast,
    value: 0,
  );

  @override
  void initState() {
    super.initState();
    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 全屏透明屏障：点菜单外任意处 = 仅清选区（不透传翻页/呼出）
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onBarrierTap,
            child: const SizedBox.expand(),
          ),
        ),
        Positioned(
          left: widget.left,
          top: widget.top,
          child: FadeTransition(
            opacity: CurvedAnimation(parent: _ctrl, curve: Curves.easeOut),
            child: ScaleTransition(
              scale: CurvedAnimation(
                  parent: _ctrl, curve: AppMotion.layerEmphasized),
              alignment: Alignment.bottomCenter,
              child: Material(
                color: const Color(0xF21E1A15),
                borderRadius: BorderRadius.circular(999),
                elevation: 12,
                shadowColor: Colors.black45,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _item(Icons.copy_rounded, '复制', widget.onCopy),
                      _item(Icons.highlight, '划线', widget.onHighlight),
                      _item(Icons.mode_comment_outlined, '想法', widget.onNote),
                      _item(Icons.auto_awesome, '问 AI', widget.onAskAI,
                          amber: true),
                      _item(Icons.edit_outlined, '改写', widget.onRewrite),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _item(IconData icon, String label, VoidCallback onTap,
      {bool amber = false}) {
    const Color text = Color(0xFFF3EAD8);
    final Color color = amber ? const Color(0xFFF0BE73) : text;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 19, color: color),
              const SizedBox(height: 2),
              Text(label,
                  style: TextStyle(fontSize: 10.5, height: 1.1, color: color)),
            ],
          ),
        ),
      ),
    );
  }
}
