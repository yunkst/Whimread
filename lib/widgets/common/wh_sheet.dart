/// UI 2.0 底部面板（design/ui-redesign-v4.html · 04 组件库）
///
/// 统一壳：24 圆角、surface 底、顶部 grip、标题+副标题+关闭。
/// 内容区由调用方提供（Aa 设置面板、番外表单、站点书架刷新等沿用）。
library;

import 'package:flutter/material.dart';

import '../../core/constants/app_radius.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';

/// 弹出 UI 2.0 底部面板并返回内容区结果。
///
/// [title] 面板标题；[sub] 标题下小字（可选）；[builder] 内容区。
Future<T?> showWhSheet<T>({
  required BuildContext context,
  required String title,
  String? sub,
  required WidgetBuilder builder,
  bool isDismissible = true,
  bool isScrollControlled = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isDismissible: isDismissible,
    isScrollControlled: isScrollControlled,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    builder: (sheetContext) => WhSheetScaffold(
      title: title,
      sub: sub,
      child: Builder(builder: builder),
    ),
  );
}

/// 面板壳（grip + 头部 + 内容）。也可单独嵌入自定义宿主。
class WhSheetScaffold extends StatelessWidget {
  final String title;
  final String? sub;
  final Widget child;

  const WhSheetScaffold({
    super.key,
    required this.title,
    this.sub,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final AppColors c = context.appColors;
    final double bottomInset = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(left: 10, right: 10, top: 10, bottom: 10 + bottomInset * 0),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.86,
        ),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // grip
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 8, bottom: 4),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: c.line2,
                  borderRadius: AppRadius.pillBr,
                ),
              ),
            ),
            // 头部
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: AppTypography.head.copyWith(color: c.ink)),
                        if (sub != null) ...[
                          const SizedBox(height: 2),
                          Text(sub!,
                              style: AppTypography.caption.copyWith(color: c.ink3)),
                        ],
                      ],
                    ),
                  ),
                  _CloseButton(onClose: () => Navigator.of(context).maybePop()),
                ],
              ),
            ),
            Flexible(child: child),
          ],
        ),
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  final VoidCallback onClose;
  const _CloseButton({required this.onClose});

  @override
  Widget build(BuildContext context) {
    final AppColors c = context.appColors;
    return Material(
      color: c.surface2,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onClose,
        child: SizedBox(
          width: 30,
          height: 30,
          child: Icon(Icons.close_rounded, size: 16, color: c.ink2),
        ),
      ),
    );
  }
}
