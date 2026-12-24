import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';
import '../agent_chat/companion_panel.dart';

/// 阅读器伴读面板容器：只负责可见性与入场/退场动画，高度和内容状态由外层持有。
class ReaderCompanionPanel extends StatelessWidget {
  final bool visible;
  final ValueNotifier<double> height;
  final String? initialDraft;
  final VoidCallback onClose;

  const ReaderCompanionPanel({
    super.key,
    required this.visible,
    required this.height,
    required this.initialDraft,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: AppMotion.layer,
      switchInCurve: AppMotion.layerEmphasized,
      switchOutCurve: AppMotion.emphasized,
      transitionBuilder: (child, animation) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: AppMotion.layerEmphasized,
          reverseCurve: AppMotion.emphasized,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.08),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
      child: visible
          ? ValueListenableBuilder<double>(
              key: const ValueKey('companion-panel'),
              valueListenable: height,
              builder: (context, heightFactor, _) => Padding(
                padding: EdgeInsets.only(
                    bottom: MediaQuery.viewInsetsOf(context).bottom),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: SizedBox(
                    height: MediaQuery.sizeOf(context).height * heightFactor,
                    child: Material(
                      color: Colors.transparent,
                      child: CompanionPanelSheet(
                        initialDraft: initialDraft,
                        initialFull: false,
                        embedded: true,
                        embeddedHeight: height,
                        onClose: onClose,
                      ),
                    ),
                  ),
                ),
              ),
            )
          : null,
    );
  }
}
