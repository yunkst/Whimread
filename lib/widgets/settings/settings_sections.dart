import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/theme/app_colors.dart';
import '../../screens/media_cache_screen.dart';
import '../../screens/onboarding/onboarding_screen.dart';
import '../../screens/preload_queue_debug_screen.dart';
import 'settings_section.dart';
import 'settings_tiles.dart';

/// 「诊断」分组：预加载队列 / 媒体缓存
class SettingsDiagnosticsSection extends StatelessWidget {
  const SettingsDiagnosticsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final appColors = context.appColors;
    return SettingsSection(
      icon: Icons.health_and_safety_outlined,
      title: '诊断',
      accentColor: appColors.warning,
      subtitle: '队列监控 · 媒体缓存',
      children: [
        SettingsNavTile(
          icon: Icons.downloading,
          iconColor: appColors.warning,
          title: const Text('预加载队列'),
          subtitle: const Text('查看和管理预加载任务'),
          onTap: () => _pushScreen(context, const PreloadQueueDebugScreen()),
        ),
        SettingsNavTile(
          icon: Icons.photo_library_outlined,
          iconColor: appColors.warning,
          title: const Text('媒体缓存'),
          subtitle: const Text('管理 AI 生成图与上传图片缓存'),
          onTap: () => _pushScreen(context, const MediaCacheScreen()),
        ),
      ],
    );
  }
}

/// 「新手」分组：新手引导
class SettingsOnboardingSection extends StatelessWidget {
  const SettingsOnboardingSection({super.key});

  @override
  Widget build(BuildContext context) {
    final appColors = context.appColors;
    return SettingsSection(
      icon: Icons.menu_book_outlined,
      title: '新手',
      accentColor: appColors.info,
      subtitle: '快速入门',
      children: [
        SettingsNavTile(
          icon: Icons.help_outline,
          iconColor: appColors.info,
          title: const Text('新手引导'),
          subtitle: const Text('重新查看首次启动引导'),
          onTap: () => _pushScreen(
            context,
            const OnboardingScreen(isReviewMode: true),
            fullscreenDialog: true,
          ),
        ),
      ],
    );
  }
}

/// 「关于」分组：版本信息 / 检查更新 / 预览版通道
class SettingsAboutSection extends StatelessWidget {
  final PackageInfo? packageInfo;
  final bool isCheckingUpdate;
  final bool isPreviewChannel;
  final VoidCallback onCheckUpdate;
  final ValueChanged<bool> onPreviewChanged;

  const SettingsAboutSection({
    super.key,
    required this.packageInfo,
    required this.isCheckingUpdate,
    required this.isPreviewChannel,
    required this.onCheckUpdate,
    required this.onPreviewChanged,
  });

  @override
  Widget build(BuildContext context) {
    final appColors = context.appColors;
    return SettingsSection(
      icon: Icons.info_outline,
      title: '关于',
      accentColor: appColors.neutral,
      subtitle: '应用信息 · 版本更新',
      children: [
        SettingsNavTile(
          icon: Icons.info_outline,
          iconColor: appColors.neutral,
          title: const Text('关于应用'),
          subtitle: Text(
            packageInfo != null
                ? '版本 ${packageInfo!.version} (${packageInfo!.buildNumber})'
                : '加载中...',
          ),
          showChevron: false,
        ),
        SettingsCheckUpdateTile(
          accentColor: appColors.neutral,
          isCheckingUpdate: isCheckingUpdate,
          isPreviewChannel: isPreviewChannel,
          onTap: onCheckUpdate,
        ),
        SettingsPreviewChannelTile(
          accentColor: appColors.neutral,
          value: isPreviewChannel,
          onChanged: onPreviewChanged,
        ),
      ],
    );
  }
}

/// 统一处理「设置项 → 子页面」的页面跳转。
Future<void> _pushScreen(
  BuildContext context,
  Widget screen, {
  bool fullscreenDialog = false,
}) {
  return Navigator.push(
    context,
    MaterialPageRoute(
      builder: (context) => screen,
      fullscreenDialog: fullscreenDialog,
    ),
  );
}
