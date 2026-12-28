import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/theme_provider.dart';
import '../common/beta_tag.dart';

/// ListTile leading 的「忙碌转圈」样式：busy 时展示 24x24 小转圈，
/// 否则展示着色图标。「修复数据库」「检查更新」两处共用。
Widget _busyLeading(bool busy, IconData icon, Color color) {
  if (busy) {
    return const SizedBox(
      width: 24,
      height: 24,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
  }
  return Icon(icon, color: color);
}

/// 通用「设置项 → 子页面」条目。
class SettingsNavTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Widget title;
  final Widget subtitle;
  final VoidCallback? onTap;
  final bool showChevron;

  const SettingsNavTile({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.showChevron = true,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: iconColor),
      title: title,
      subtitle: subtitle,
      trailing: showChevron ? const Icon(Icons.arrow_forward_ios) : null,
      onTap: onTap,
    );
  }
}

/// 「生图模型管理」设置项（Beta）。
class SettingsImageModelTile extends StatelessWidget {
  final Color accentColor;
  final VoidCallback onTap;

  const SettingsImageModelTile({
    super.key,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SettingsNavTile(
      icon: Icons.image_outlined,
      iconColor: accentColor,
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: const [
          Flexible(child: Text('生图模型管理')),
          SizedBox(width: 6),
          BetaTag(),
        ],
      ),
      subtitle: const Text('下载/导入模型包供 Agent 出图（Beta）'),
      onTap: onTap,
    );
  }
}

/// 「主题模式」设置项：加载中 / 失败时仅展示对应副标题且不可点。
class SettingsThemeModeTile extends StatelessWidget {
  final Color accentColor;
  final AsyncValue<ThemeState> themeAsync;
  final VoidCallback onTap;

  const SettingsThemeModeTile({
    super.key,
    required this.accentColor,
    required this.themeAsync,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return themeAsync.when(
      data: (themeState) {
        return ListTile(
          leading: Icon(Icons.palette_outlined, color: accentColor),
          title: const Text('主题模式'),
          subtitle: Text(_getThemeModeText(themeState.themeMode)),
          trailing: const Icon(Icons.arrow_forward_ios),
          onTap: onTap,
        );
      },
      loading: () => ListTile(
        leading: Icon(Icons.palette_outlined, color: accentColor),
        title: const Text('主题模式'),
        subtitle: const Text('加载中...'),
      ),
      error: (_, __) => ListTile(
        leading: Icon(Icons.palette_outlined, color: accentColor),
        title: const Text('主题模式'),
        subtitle: const Text('加载失败'),
      ),
    );
  }

  /// 获取主题模式显示文本
  String _getThemeModeText(AppThemeMode mode) {
    switch (mode) {
      case AppThemeMode.light:
        return '亮色模式';
      case AppThemeMode.dark:
        return '暗色模式';
      case AppThemeMode.system:
        return '跟随系统';
    }
  }
}

/// 「备份与恢复」设置项：导出白名单数据或从 .whimread 文件恢复。
class SettingsBackupTile extends StatelessWidget {
  final Color accentColor;
  final bool isBackingUp;
  final bool isRestoring;
  final VoidCallback? onTap;

  const SettingsBackupTile({
    super.key,
    required this.accentColor,
    required this.isBackingUp,
    required this.isRestoring,
    required this.onTap,
  });

  bool get _isBackupBusy => isBackingUp || isRestoring;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: _busyLeading(_isBackupBusy, Icons.backup_outlined, accentColor),
      title: const Text('备份与恢复'),
      subtitle: Text(isBackingUp
          ? '正在导出备份，请勿关闭应用…'
          : isRestoring
              ? '正在恢复备份，请勿关闭应用…'
              : '导出或恢复书架、阅读设置与白名单偏好'),
      trailing: _isBackupBusy ? null : const Icon(Icons.arrow_forward_ios),
      onTap: _isBackupBusy ? null : onTap,
    );
  }
}

/// 「修复数据库」设置项：进行中时 leading 换小转圈并禁点。
class SettingsRepairDatabaseTile extends StatelessWidget {
  final Color accentColor;
  final bool isRepairing;
  final bool isBackupBusy;
  final VoidCallback? onTap;

  const SettingsRepairDatabaseTile({
    super.key,
    required this.accentColor,
    required this.isRepairing,
    required this.isBackupBusy,
    required this.onTap,
  });

  bool get _busy => isRepairing || isBackupBusy;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: _busyLeading(_busy, Icons.build_outlined, accentColor),
      title: const Text('修复数据库'),
      subtitle: Text(isRepairing
          ? '正在修复数据库…'
          : isBackupBusy
              ? '备份或恢复期间不可修复数据库'
              : '补全缺失的表和列（不影响现有数据）'),
      trailing: _busy ? null : const Icon(Icons.arrow_forward_ios),
      onTap: _busy ? null : onTap,
    );
  }
}

/// 「检查更新」设置项：检查中时 leading 换小转圈并禁点。
class SettingsCheckUpdateTile extends StatelessWidget {
  final Color accentColor;
  final bool isCheckingUpdate;
  final bool isPreviewChannel;
  final VoidCallback? onTap;

  const SettingsCheckUpdateTile({
    super.key,
    required this.accentColor,
    required this.isCheckingUpdate,
    required this.isPreviewChannel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading:
          _busyLeading(isCheckingUpdate, Icons.system_update_alt, accentColor),
      title: const Text('检查更新'),
      subtitle: Text(
        isPreviewChannel ? '当前通道：预览版' : '查看是否有新版本可用',
      ),
      trailing: isCheckingUpdate ? null : const Icon(Icons.arrow_forward_ios),
      onTap: isCheckingUpdate ? null : onTap,
    );
  }
}

/// 「获取预览版」开关设置项。
class SettingsPreviewChannelTile extends StatelessWidget {
  final Color accentColor;
  final bool value;
  final ValueChanged<bool> onChanged;

  const SettingsPreviewChannelTile({
    super.key,
    required this.accentColor,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      secondary: Icon(Icons.bug_report_outlined, color: accentColor),
      title: const Text('获取预览版'),
      subtitle: const Text('开启后可收到最新的预览版本'),
      value: value,
      onChanged: onChanged,
    );
  }
}
