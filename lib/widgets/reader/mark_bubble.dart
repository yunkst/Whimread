/// 批注气泡（UI 2.0 P2 · design/ui-redesign-v4 05 节 pop）
///
/// 锚定选区/标记位置的浮层气泡：
/// - [showNoteBubble]：写想法（textarea + 取消/保存），保存空内容落
///   「（未填写内容）」（设计稿语义）
/// - [showMarkBubble]：点正文尾随标记回看已有标注（引文/批注/删除/问 AI；
///   AI 批注的主按钮是「按批注重写」）
library;

import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';
import '../../core/constants/app_radius.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../models/reader_mark.dart';

/// 在 [anchor]（全局坐标）附近弹出「写想法」气泡；保存回调带回批注文本。
///
/// 返回可重复调用的关闭句柄（调用方在页面 dispose/清选区时摘除，防残留）。
VoidCallback showNoteBubble({
  required BuildContext context,
  required Offset anchor,
  String initialNote = '',
  required ValueChanged<String> onSave,
}) {
  late final OverlayEntry entry;
  final bubbleKey = GlobalKey<_NoteBubbleState>();
  final OverlayState overlay = Overlay.of(context, rootOverlay: true);
  bool closed = false;

  void remove() {
    if (entry.mounted) entry.remove();
  }

  void close({VoidCallback? afterClosed}) {
    if (closed) {
      afterClosed?.call();
      return;
    }
    closed = true;
    // 先撤销输入焦点，再反向淡出，避免键盘/光标在浮层消失后残留。
    FocusManager.instance.primaryFocus?.unfocus();
    final state = bubbleKey.currentState;
    if (state == null) {
      remove();
      afterClosed?.call();
      return;
    }
    state.closeAnimated(() {
      remove();
      afterClosed?.call();
    });
  }

  entry = OverlayEntry(
    builder: (overlayContext) {
      final double screenW = MediaQuery.sizeOf(overlayContext).width;
      final double screenH = MediaQuery.sizeOf(overlayContext).height;
      final double bubbleW =
          (280.0).clamp(0.0, (screenW - 32).clamp(0.0, 280.0));
      final double minTop = MediaQuery.paddingOf(overlayContext).top + 8;
      // 键盘弹出时可视底边上移：气泡必须落在键盘上方，不被遮挡
      final double visibleH =
          screenH - MediaQuery.viewInsetsOf(overlayContext).bottom;
      final double maxTop = (visibleH - 260).clamp(minTop, screenH);
      // 垂直：参照点上方空间足够则弹上方（间距 10），否则下方
      final bool openUp = anchor.dy > visibleH * 0.45;
      final double left =
          ((anchor.dx - bubbleW / 2)).clamp(16.0, screenW - bubbleW - 16);
      final double top = (openUp ? anchor.dy - 10 - 260 : anchor.dy + 10)
          .clamp(minTop, maxTop);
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
              key: bubbleKey,
              initialNote: initialNote,
              onSave: (note) => close(afterClosed: () => onSave(note)),
              onCancel: () => close(),
            ),
          ),
        ],
      );
    },
  );
  overlay.insert(entry);
  return close;
}

class _NoteBubble extends StatefulWidget {
  final String initialNote;
  final ValueChanged<String> onSave;
  final VoidCallback onCancel;

  const _NoteBubble({
    super.key,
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
  VoidCallback? _onClosed;
  bool _closing = false;
  bool _closed = false;

  void closeAnimated(VoidCallback onClosed) {
    _onClosed = onClosed;
    if (_closed) {
      _finishClose();
      return;
    }
    if (_closing) return;
    _closing = true;
    _focus.unfocus();
    _ctrl.reverse().whenComplete(_finishClose);
  }

  void _finishClose() {
    if (_closed) return;
    _closed = true;
    final callback = _onClosed;
    _onClosed = null;
    callback?.call();
  }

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
    _onClosed = null;
    _controller.dispose();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppColors c = context.appColors;
    return FadeTransition(
      opacity: CurvedAnimation(parent: _ctrl, curve: AppMotion.emphasized),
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
                  Icon(Icons.mode_comment_outlined, size: 14, color: c.accent2),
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
                style: AppTypography.bodyProse
                    .copyWith(fontSize: 13.5, height: 1.6, color: c.ink),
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
                    borderSide:
                        BorderSide(color: c.accent2.withValues(alpha: 0.38)),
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
                        final String text = _controller.text.trim().isEmpty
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

/// 点正文尾随标记后的回看气泡：标题按类型 + 引文块 + 批注正文 +
/// [删除][问 AI]（AI 批注为 [按批注重写]）。
///
/// 返回可重复调用的关闭句柄（调用方在页面 dispose 时摘除，防跨页面残留）。
VoidCallback showMarkBubble({
  required BuildContext context,
  required Offset anchor,
  required ReaderMark mark,
  required VoidCallback onDelete,
  required ValueChanged<String> onAskAI,
  required VoidCallback onRewrite,
}) {
  late final OverlayEntry entry;
  final bubbleKey = GlobalKey<_MarkReviewBubbleState>();
  final OverlayState overlay = Overlay.of(context, rootOverlay: true);
  bool closed = false;

  void remove() {
    if (entry.mounted) entry.remove();
  }

  void close({VoidCallback? afterClosed}) {
    if (closed) {
      afterClosed?.call();
      return;
    }
    closed = true;
    FocusManager.instance.primaryFocus?.unfocus();
    final state = bubbleKey.currentState;
    if (state == null) {
      remove();
      afterClosed?.call();
      return;
    }
    state.closeAnimated(() {
      remove();
      afterClosed?.call();
    });
  }

  entry = OverlayEntry(
    builder: (overlayContext) {
      final double screenW = MediaQuery.sizeOf(overlayContext).width;
      final double screenH = MediaQuery.sizeOf(overlayContext).height;
      final double bubbleW =
          (280.0).clamp(0.0, (screenW - 32).clamp(0.0, 280.0));
      final double minTop = MediaQuery.paddingOf(overlayContext).top + 8;
      final double visibleH =
          screenH - MediaQuery.viewInsetsOf(overlayContext).bottom;
      final double maxTop = (visibleH - 240).clamp(minTop, screenH);
      final bool openUp = anchor.dy > visibleH * 0.45;
      final double left =
          ((anchor.dx - bubbleW / 2)).clamp(16.0, screenW - bubbleW - 16);
      final double top = (openUp ? anchor.dy - 10 - 240 : anchor.dy + 10)
          .clamp(minTop, maxTop);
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
            child: _MarkReviewBubble(
              key: bubbleKey,
              mark: mark,
              onDelete: () => close(afterClosed: onDelete),
              onAskAI: (q) => close(afterClosed: () => onAskAI(q)),
              onRewrite: () => close(afterClosed: onRewrite),
            ),
          ),
        ],
      );
    },
  );
  overlay.insert(entry);
  return close;
}

class _MarkReviewBubble extends StatefulWidget {
  final ReaderMark mark;
  final VoidCallback onDelete;
  final ValueChanged<String> onAskAI;
  final VoidCallback onRewrite;

  const _MarkReviewBubble({
    super.key,
    required this.mark,
    required this.onDelete,
    required this.onAskAI,
    required this.onRewrite,
  });

  @override
  State<_MarkReviewBubble> createState() => _MarkReviewBubbleState();
}

class _MarkReviewBubbleState extends State<_MarkReviewBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: AppMotion.base,
    value: 0,
  );
  VoidCallback? _onClosed;
  bool _closing = false;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _ctrl.forward();
  }

  void closeAnimated(VoidCallback onClosed) {
    _onClosed = onClosed;
    if (_closed) {
      _finishClose();
      return;
    }
    if (_closing) return;
    _closing = true;
    _ctrl.reverse().whenComplete(_finishClose);
  }

  void _finishClose() {
    if (_closed) return;
    _closed = true;
    final callback = _onClosed;
    _onClosed = null;
    callback?.call();
  }

  @override
  void dispose() {
    _onClosed = null;
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppColors c = context.appColors;
    final mark = widget.mark;
    final (String title, IconData icon) = switch (mark.kind) {
      ReaderMarkKind.ai => ('AI 批注', Icons.auto_awesome),
      ReaderMarkKind.highlight => ('划线', Icons.highlight),
      ReaderMarkKind.note => ('我的想法', Icons.mode_comment_outlined),
    };

    return FadeTransition(
      opacity: CurvedAnimation(parent: _ctrl, curve: AppMotion.emphasized),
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
                  Icon(icon, size: 14, color: c.accent2),
                  const SizedBox(width: 6),
                  Text(title,
                      style: AppTypography.label.copyWith(color: c.accent2)),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: c.surface2,
                  borderRadius: BorderRadius.circular(10),
                ),
                constraints: const BoxConstraints(maxHeight: 84),
                child: Text(
                  '"${mark.selectedText}"',
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodyProse
                      .copyWith(fontSize: 12.5, height: 1.65, color: c.ink),
                ),
              ),
              if (mark.note.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  mark.note,
                  maxLines: 6,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodyProse
                      .copyWith(fontSize: 14, height: 1.7, color: c.ink),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: widget.onDelete,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: c.line2),
                        ),
                        child: Text('删除',
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: c.ink2)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: InkWell(
                      onTap: mark.kind == ReaderMarkKind.ai
                          ? widget.onRewrite
                          : () => widget.onAskAI(mark.selectedText),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: c.ink,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          mark.kind == ReaderMarkKind.ai ? '按批注重写' : '问 AI',
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: c.surface),
                        ),
                      ),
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
}
