import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'prompt_tag_management_screen.dart';
import 'agent_memory_management_screen.dart';
import 'image_model_management_screen.dart';
import 'log_viewer_screen.dart';
import 'llm_provider_management_screen.dart';
import '../widgets/common/beta_tag.dart';
import '../widgets/common/library_app_bar.dart';
import 'preload_queue_debug_screen.dart';
import '../services/app_update_service.dart';
import '../services/logger_service.dart';
import '../widgets/app_update_dialog.dart';
import '../utils/toast_utils.dart';
import '../core/providers/theme_provider.dart';
import '../core/providers/llm_providers_provider.dart';
import '../core/database/database_connection.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../screens/onboarding/onboarding_screen.dart';
import 'media_cache_screen.dart';
import '../widgets/theme_mode_dialog.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  PackageInfo? _packageInfo;
  bool _isCheckingUpdate = false;
  bool _isPreviewChannel = false;
  bool _isRepairing = false;

  @override
  void initState() {
    super.initState();
    _loadPackageInfo();
    _loadPreviewChannel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final notifier = ref.read(llmProvidersProvider.notifier);
      if (!ref.read(llmProvidersProvider).loaded) {
        notifier.load();
      }
    });
  }

  /// 「AI 供应商」副标题：当前生效供应商 + 模型。
  String _providerSubtitle(LlmProvidersState state) {
    if (!state.loaded) {
      return state.loading ? '加载中…' : '点击配置 AI 供应商';
    }
    final active = state.active;
    if (active == null) return '点击配置 AI 供应商';
    final model = active.model.isEmpty ? '未选模型' : active.model;
    return '${active.name} · $model';
  }

  Future<void> _loadPreviewChannel() async {
    final enabled = await AppUpdateService.isPreviewChannelEnabled();
    if (mounted) {
      setState(() {
        _isPreviewChannel = enabled;
      });
    }
  }

  Future<void> _loadPackageInfo() async {
    final info = await PackageInfo.fromPlatform();
    if (mounted) {
      setState(() {
        _packageInfo = info;
      });
    }
  }

  Future<void> _checkForUpdate() async {
    setState(() {
      _isCheckingUpdate = true;
    });

    try {
      final updateService = AppUpdateService();
      final previewEnabled =
          await AppUpdateService.isPreviewChannelEnabled();

      final latestVersion = await updateService.checkForUpdate(
        forceCheck: true,
        includePrerelease: previewEnabled,
      );

      if (!mounted) return;

      setState(() {
        _isCheckingUpdate = false;
      });

      if (latestVersion != null) {
        final currentInfo = await PackageInfo.fromPlatform();
        final isNewVersion = updateService.hasNewVersion(
          currentInfo.version,
          latestVersion.version,
        );

        if (mounted) {
          await showAppUpdateDialog(
            context,
            version: latestVersion,
            updateService: updateService,
            isNewVersion: isNewVersion,
          );
        }
      } else {
        if (mounted) {
          ToastUtils.show('当前已是最新版本');
        }
      }
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '检查更新失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.network,
        tags: ['update', 'check', 'failed'],
      );
      if (mounted) {
        setState(() {
          _isCheckingUpdate = false;
        });
        ToastUtils.showError('检查更新失败: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeAsync = ref.watch(themeNotifierProvider);

    return Scaffold(
      appBar: LibraryAppBar(title: '设置'),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          // ── AI 组 ─────────────────────────────────────────────
          _buildAiSection(themeAsync),
          // ── 数据组 ────────────────────────────────────────────
          _buildDataSection(),
          // ── 诊断组 ────────────────────────────────────────────
          _buildDiagnosticsSection(),
          // ── 新手组 ────────────────────────────────────────────
          _buildOnboardingSection(),
          // ── 关于组 ────────────────────────────────────────────
          _buildAboutSection(),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════
  // 分组构建
  // ═══════════════════════════════════════════════════════════════

  /// 「AI」分组：供应商 / 写作技巧 / 生图 / 记忆 / 主题
  Widget _buildAiSection(AsyncValue<ThemeState> themeAsync) {
    final appColors = context.appColors;
    return _SettingsSection(
      icon: Icons.auto_awesome_outlined,
      title: 'AI',
      accentColor: appColors.agentAccent,
      subtitle: '供应商 · 智能助手 · 主题偏好',
      children: [
        _buildProviderTile(appColors),
        _buildPromptTagTile(appColors),
        _buildImageModelTile(appColors),
        _buildAgentMemoryTile(appColors),
        _buildThemeModeTile(appColors, themeAsync),
      ],
    );
  }

  /// 「数据」分组：数据库修复 / 应用日志
  Widget _buildDataSection() {
    final appColors = context.appColors;
    return _SettingsSection(
      icon: Icons.storage_outlined,
      title: '数据',
      accentColor: appColors.success,
      subtitle: '数据库 · 应用日志',
      children: [
        _buildRepairDatabaseTile(appColors),
        _buildLogTile(appColors),
      ],
    );
  }

  /// 「诊断」分组：预加载队列 / 媒体缓存
  Widget _buildDiagnosticsSection() {
    final appColors = context.appColors;
    return _SettingsSection(
      icon: Icons.health_and_safety_outlined,
      title: '诊断',
      accentColor: appColors.warning,
      subtitle: '队列监控 · 媒体缓存',
      children: [
        _buildPreloadQueueTile(appColors),
        _buildMediaCacheTile(appColors),
      ],
    );
  }

  /// 「新手」分组：新手引导
  Widget _buildOnboardingSection() {
    final appColors = context.appColors;
    return _SettingsSection(
      icon: Icons.menu_book_outlined,
      title: '新手',
      accentColor: appColors.info,
      subtitle: '快速入门',
      children: [
        _buildOnboardingTile(appColors),
      ],
    );
  }

  /// 「关于」分组：版本信息 / 检查更新 / 预览版通道
  Widget _buildAboutSection() {
    final appColors = context.appColors;
    return _SettingsSection(
      icon: Icons.info_outline,
      title: '关于',
      accentColor: appColors.neutral,
      subtitle: '应用信息 · 版本更新',
      children: [
        _buildAboutAppTile(appColors),
        _buildCheckUpdateTile(appColors),
        _buildPreviewChannelTile(appColors),
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════════
  // 设置项构建
  // ═══════════════════════════════════════════════════════════════

  /// 「AI 供应商」设置项：当前生效供应商 + 模型；点击进入管理页。
  Widget _buildProviderTile(AppColors appColors) {
    return ListTile(
      leading: Icon(Icons.power_outlined, color: appColors.agentAccent),
      title: const Text('AI 供应商'),
      subtitle: Text(_providerSubtitle(ref.watch(llmProvidersProvider))),
      trailing: const Icon(Icons.arrow_forward_ios),
      onTap: () {
        _pushScreen(const LlmProviderManagementScreen());
      },
    );
  }

  /// 「写作技巧管理」设置项
  Widget _buildPromptTagTile(AppColors appColors) {
    return ListTile(
      leading: Icon(Icons.label_outline, color: appColors.agentAccent),
      title: const Text('写作技巧管理'),
      subtitle: const Text('管理 AI 写作的技巧分类和 Prompt 文本'),
      trailing: const Icon(Icons.arrow_forward_ios),
      onTap: () => _pushScreen(const PromptTagManagementScreen()),
    );
  }

  /// 「生图模型管理」设置项（Beta）
  Widget _buildImageModelTile(AppColors appColors) {
    return ListTile(
      leading: Icon(Icons.image_outlined, color: appColors.agentAccent),
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: const [
          Text('生图模型管理'),
          SizedBox(width: 6),
          BetaTag(),
        ],
      ),
      subtitle: const Text('下载/导入模型包供 Agent 出图（Beta）'),
      trailing: const Icon(Icons.arrow_forward_ios),
      onTap: () => _pushScreen(const ImageModelManagementScreen()),
    );
  }

  /// 「Agent 记忆管理」设置项
  Widget _buildAgentMemoryTile(AppColors appColors) {
    return ListTile(
      leading: Icon(Icons.psychology_outlined, color: appColors.agentAccent),
      title: const Text('Agent 记忆管理'),
      subtitle: const Text('查看和管理 Agent 各场景的经验记忆'),
      trailing: const Icon(Icons.arrow_forward_ios),
      onTap: () => _pushScreen(const AgentMemoryManagementScreen()),
    );
  }

  /// 「主题模式」设置项：加载中 / 失败时仅展示对应副标题且不可点。
  Widget _buildThemeModeTile(
    AppColors appColors,
    AsyncValue<ThemeState> themeAsync,
  ) {
    return themeAsync.when(
      data: (themeState) {
        return ListTile(
          leading:
              Icon(Icons.palette_outlined, color: appColors.agentAccent),
          title: const Text('主题模式'),
          subtitle: Text(_getThemeModeText(themeState.themeMode)),
          trailing: const Icon(Icons.arrow_forward_ios),
          onTap: () => ThemeModeDialog.show(context, ref),
        );
      },
      loading: () => ListTile(
        leading:
            Icon(Icons.palette_outlined, color: appColors.agentAccent),
        title: const Text('主题模式'),
        subtitle: const Text('加载中...'),
      ),
      error: (_, __) => ListTile(
        leading:
            Icon(Icons.palette_outlined, color: appColors.agentAccent),
        title: const Text('主题模式'),
        subtitle: const Text('加载失败'),
      ),
    );
  }

  /// 「修复数据库」设置项：进行中时 leading 换小转圈并禁点。
  Widget _buildRepairDatabaseTile(AppColors appColors) {
    return ListTile(
      leading: _busyLeading(_isRepairing, Icons.build_outlined, appColors.success),
      title: const Text('修复数据库'),
      subtitle: const Text('补全缺失的表和列（不影响现有数据）'),
      trailing: _isRepairing ? null : const Icon(Icons.arrow_forward_ios),
      onTap: _isRepairing ? null : _handleRepairDatabase,
    );
  }

  /// 「应用日志」设置项
  Widget _buildLogTile(AppColors appColors) {
    return ListTile(
      leading: Icon(Icons.bug_report_outlined, color: appColors.success),
      title: const Text('应用日志'),
      subtitle: const Text('查看、复制或清空应用日志'),
      trailing: const Icon(Icons.arrow_forward_ios),
      onTap: () => _pushScreen(const LogViewerScreen()),
    );
  }

  /// 「预加载队列」设置项
  Widget _buildPreloadQueueTile(AppColors appColors) {
    return ListTile(
      leading: Icon(Icons.downloading, color: appColors.warning),
      title: const Text('预加载队列'),
      subtitle: const Text('查看和管理预加载任务'),
      trailing: const Icon(Icons.arrow_forward_ios),
      onTap: () => _pushScreen(const PreloadQueueDebugScreen()),
    );
  }

  /// 「媒体缓存」设置项
  Widget _buildMediaCacheTile(AppColors appColors) {
    return ListTile(
      leading:
          Icon(Icons.photo_library_outlined, color: appColors.warning),
      title: const Text('媒体缓存'),
      subtitle: const Text('管理 AI 生成图/视频与上传图片缓存'),
      trailing: const Icon(Icons.arrow_forward_ios),
      onTap: () => _pushScreen(const MediaCacheScreen()),
    );
  }

  /// 「新手引导」设置项：以 fullscreenDialog 形式重新进入引导。
  Widget _buildOnboardingTile(AppColors appColors) {
    return ListTile(
      leading: Icon(Icons.help_outline, color: appColors.info),
      title: const Text('新手引导'),
      subtitle: const Text('重新查看首次启动引导'),
      trailing: const Icon(Icons.arrow_forward_ios),
      onTap: () => _pushScreen(
        const OnboardingScreen(isReviewMode: true),
        fullscreenDialog: true,
      ),
    );
  }

  /// 「关于应用」设置项：展示版本号。
  Widget _buildAboutAppTile(AppColors appColors) {
    return ListTile(
      leading: Icon(Icons.info_outline, color: appColors.neutral),
      title: const Text('关于应用'),
      subtitle: Text(
        _packageInfo != null
            ? '版本 ${_packageInfo!.version} (${_packageInfo!.buildNumber})'
            : '加载中...',
      ),
    );
  }

  /// 「检查更新」设置项：检查中时 leading 换小转圈并禁点。
  Widget _buildCheckUpdateTile(AppColors appColors) {
    return ListTile(
      leading:
          _busyLeading(_isCheckingUpdate, Icons.system_update_alt, appColors.neutral),
      title: const Text('检查更新'),
      subtitle: Text(
        _isPreviewChannel ? '当前通道：预览版' : '查看是否有新版本可用',
      ),
      trailing: _isCheckingUpdate ? null : const Icon(Icons.arrow_forward_ios),
      onTap: _isCheckingUpdate ? null : _checkForUpdate,
    );
  }

  /// 「获取预览版」开关设置项
  Widget _buildPreviewChannelTile(AppColors appColors) {
    return SwitchListTile(
      secondary: Icon(Icons.bug_report_outlined, color: appColors.neutral),
      title: const Text('获取预览版'),
      subtitle: const Text('开启后可收到最新的预览版本'),
      value: _isPreviewChannel,
      onChanged: _handlePreviewChannelChanged,
    );
  }

  // ═══════════════════════════════════════════════════════════════
  // 通用辅助
  // ═══════════════════════════════════════════════════════════════

  /// 统一处理「设置项 → 子页面」的页面跳转。
  Future<void> _pushScreen(Widget screen, {bool fullscreenDialog = false}) {
    return Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => screen,
        fullscreenDialog: fullscreenDialog,
      ),
    );
  }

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

  // ═══════════════════════════════════════════════════════════════
  // 对话框
  // ═══════════════════════════════════════════════════════════════

  /// 预览版通道开关：关闭直接生效；开启前弹确认对话框。
  Future<void> _handlePreviewChannelChanged(bool value) async {
    if (!value) {
      await AppUpdateService.setPreviewChannelEnabled(false);
      if (!mounted) return;
      setState(() {
        _isPreviewChannel = false;
      });
      return;
    }

    final confirmed = await _showPreviewChannelConfirmDialog();
    if (confirmed != true) return;

    await AppUpdateService.setPreviewChannelEnabled(true);
    if (!mounted) return;
    setState(() {
      _isPreviewChannel = true;
    });
  }

  /// 「开启预览版通道」确认对话框（文案与橙色确认按钮保持原样）。
  Future<bool?> _showPreviewChannelConfirmDialog() {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('⚠️ 开启预览版通道'),
        content: const Text(
          '预览版极不稳定，可能存在崩溃、数据丢失等问题，强烈不建议开启。\n\n'
          '仅建议开发者和测试人员在专用设备上使用。\n\n'
          '确定要继续开启吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认开启', style: TextStyle(color: Colors.orange)),
          ),
        ],
      ),
    );
  }

  /// 处理数据库修复
  Future<void> _handleRepairDatabase() async {
    final confirmed = await _showRepairDatabaseConfirmDialog();
    if (confirmed != true) return;

    setState(() {
      _isRepairing = true;
    });

    try {
      final connection = DatabaseConnection();
      await connection.repairDatabase();

      if (mounted) {
        setState(() {
          _isRepairing = false;
        });
        ToastUtils.showSuccess('数据库修复完成');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isRepairing = false;
        });
        ToastUtils.showError('修复失败: $e');
      }
    }
  }

  /// 「修复数据库」确认对话框（文案保持原样）。
  Future<bool?> _showRepairDatabaseConfirmDialog() {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('修复数据库'),
        content: const Text(
            '将重新执行所有数据库迁移，补全缺失的表和列。\n此操作不会删除现有数据。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认修复'),
          ),
        ],
      ),
    );
  }
}

/// 设置页分组卡片（书馆美学风格）
///
/// 顶部 section header（图标 + 衬线大字 + 可选副标题），
/// 下方承载一组业务 ListTile，圆角 12，elevation 0。
class _SettingsSection extends StatelessWidget {
  const _SettingsSection({
    required this.icon,
    required this.title,
    required this.accentColor,
    required this.children,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final Color accentColor;
  final List<Widget> children;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    final List<Widget> body = [];
    for (var i = 0; i < children.length; i++) {
      body.add(children[i]);
      if (i != children.length - 1) {
        body.add(Divider(
          height: 0,
          thickness: 0.4,
          indent: 16,
          endIndent: 16,
          color: colorScheme.outlineVariant.withValues(alpha: 0.4),
        ));
      }
    }

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 16),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.5),
          width: 0.6,
        ),
      ),
      color: colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.08),
              border: Border(
                bottom: BorderSide(
                  color: accentColor.withValues(alpha: 0.25),
                  width: 0.6,
                ),
              ),
            ),
            child: Row(
              children: [
                Icon(icon, size: 16, color: accentColor),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: AppTypography.shelfTitle.copyWith(
                    fontSize: 14,
                    color: colorScheme.onSurface,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: 11,
                        color: colorScheme.onSurfaceVariant,
                        letterSpacing: 0.2,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                    ),
                  ),
                ],
              ],
            ),
          ),
          ...body,
        ],
      ),
    );
  }
}
