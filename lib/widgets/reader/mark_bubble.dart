/// 批注气泡（UI 2.0 P2 · design/ui-redesign-v4 05 节 pop）
///
/// 锚定选区/标记位置的浮层气泡：
/// - [showNoteBubble]：写想法（textarea + 取消/保存），保存空内容落
///   「（未填写内容）」（设计稿语义）
/// - 回看气泡（划线/想法/AI 批注）在 C4 随正文标记一起接入
library;

import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';
import '../../core/constants/app_radius.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';

/// 在 [anchor]（全局坐标）附近弹出「写想法」气泡；保存回调带回批注文本。
void showNoteBubble({
  required BuildContext context,
  required Offset anchor,
  String initialNote = '',
  required ValueChanged<String> onSave,
}) {
  late final OverlayEntry entry;
  final OverlayState overlay = Overlay.of(context, rootOverlay: true);

  void close() {
    if (entry.mounted) entry.remove();
  }

  entry = OverlayEntry(
    builder: (overlayContext) {
      final double screenW = MediaQuery.sizeOf(overlayContext).width;
      final double screenH = MediaQuery.sizeOf(overlayContext).height;
      final double bubbleW =
          (280.0).clamp(0.0, (screenW - 32).clamp(0.0, 280.0));
      // 垂直：参照点上方空间足够则弹上方（间距 10），否则下方
      final bool openUp = anchor.dy > screenH * 0.45;
      final double left =
          ((anchor.dx - bubbleW / 2)).clamp(16.0, screenW - bubbleW - 16);
      final double top = openUp
          ? (anchor.dy - 10 - 260).clamp(
              MediaQuery.paddingOf(overlayContext).top + 8, double.infinity)
          : (anchor.dy + 10).clamp(0, screenH - 300);
      return Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: close,
              child: const SizedBox.expand(),
            ),
          ),
          Positioned(
            left: left,
            top: top,
            width: bubbleW,
            child: _NoteBubble(
              initialNote: initialNote,
              onSave: (note) {
                close();
                onSave(note);
              },
              onCancel: close,
            ),
          ),
        ],
      );
    },
  );
  overlay.insert(entry);
}

class _NoteBubble extends StatefulWidget {
  final String initialNote;
  final ValueChanged<String> onSave;
  final VoidCallback onCancel;

  const _NoteBubble({
    required this.initialNote,
    required this.onSave,
    required this.onCancel,
  });

  @override
  State<_NoteBubble> createState() => _NoteBubbleState();
}

class _NoteBubbleState extends State<_NoteBubble>
    with SingleTickerProviderStateMixin {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialNote);
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: AppMotion.base,
    value: 0,
  );
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _ctrl.forward();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppColors c = context.appColors;
    return FadeTransition(
      opacity: CurvedAnimation(parent: _ctrl, curve: Curves.easeOut),
      child: Material(
        color: c.surface,
        borderRadius: BorderRadius.circular(16),
        elevation: 8,
        shadowColor: Colors.black38,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.mode_comment_outlined,
                      size: 14, color: c.accent2),
                  const SizedBox(width: 6),
                  Text('写想法',
                      style: AppTypography.label.copyWith(color: c.ink)),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _controller,
                focusNode: _focus,
                maxLines: 4,
                maxLength: 1000,
                style: AppTypography.bodyProse.copyWith(
                    fontSize: 13.5, height: 1.6, color: c.ink),
                decoration: InputDecoration(
                  hintText: '这一段让你想到了什么…',
                  hintStyle: AppTypography.bodyProse
                      .copyWith(fontSize: 13.5, color: c.ink3),
                  filled: true,
                  fillColor: c.surface2,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    borderSide: BorderSide(color: c.line2),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    borderSide: BorderSide(color: c.line2),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    borderSide: BorderSide(
                        color: c.accent2.withValues(alpha: 0.38)),
                  ),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _bubbleButton(
                      label: '取消',
                      primary: false,
                      onTap: widget.onCancel,
                      c: c,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _bubbleButton(
                      label: '保存',
                      primary: true,
                      onTap: () {
                        final String text =
                            _controller.text.trim().isEmpty
                                ? '（未填写内容）'
                                : _controller.text.trim();
                        widget.onSave(text);
                      },
                      c: c,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bubbleButton({
    required String label,
    required bool primary,
    required VoidCallback onTap,
    required AppColors c,
  }) {
    return Material(
      color: primary ? c.ink : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: primary ? BorderSide.none : BorderSide(color: c.line2),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 34,
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: primary ? c.surface : c.ink2,
            ),
          ),
        ),
      ),
    );
  }
}
