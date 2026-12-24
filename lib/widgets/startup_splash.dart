import 'package:flutter/material.dart';

import '../core/theme/app_colors.dart';

/// 启动链路统一背景色（暗夜书馆炭纸），与原生启动屏保持一致。
final Color kStartupSplashBackground = AppColors.dark.paper;

/// 品牌开屏层。
///
/// 覆盖 Flutter 首帧到资源门卫放行的整段过渡期：主题异步加载、
/// onboarding 状态读取、启动资源校验都发生在这一层之后，用户看到
/// 的是一段连续的品牌动画，而不是白屏与 spinner 交替闪烁。
///
/// 全部使用 AppColors 品牌令牌；主题未注入时沿用暗夜书馆启动底色，
/// 与原生启动屏保持一致。
class AppStartupSplash extends StatefulWidget {
  const AppStartupSplash({super.key});

  @override
  State<AppStartupSplash> createState() => _AppStartupSplashState();
}

class _AppStartupSplashState extends State<AppStartupSplash>
    with SingleTickerProviderStateMixin {
  /// 品牌标记呼吸动画：缓慢往复，传达「加载进行中」而非卡死。
  late final AnimationController _breatheController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat(reverse: true);

  late final Animation<double> _breatheScale = Tween<double>(
    begin: 0.97,
    end: 1.04,
  ).animate(
      CurvedAnimation(parent: _breatheController, curve: Curves.easeInOut));

  @override
  void dispose() {
    _breatheController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return ColoredBox(
      color: colors.paper,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOut,
        builder: (context, opacity, child) =>
            Opacity(opacity: opacity, child: child),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ScaleTransition(scale: _breatheScale, child: _brandMark),
              const SizedBox(height: 24),
              Text(
                '随心阅读',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 4,
                  color: colors.ink,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'WHIMREAD',
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 6,
                  color: colors.inkSoft,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 品牌标记：琥珀渐变圆角方块 + 书本图标（渐变与 Agent FAB 同源）。
  Widget get _brandMark {
    final colors = context.appColors;
    return Container(
      width: 92,
      height: 92,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [colors.agentAccent, colors.chatButtonPrimary],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: colors.agentAccent.withValues(alpha: 0.2),
            blurRadius: 48,
            spreadRadius: 8,
          ),
        ],
      ),
      child: ExcludeSemantics(
        child: Icon(
          Icons.auto_stories,
          size: 46,
          color: colors.paper,
        ),
      ),
    );
  }
}
