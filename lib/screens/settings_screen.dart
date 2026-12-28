import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'prompt_tag_management_screen.dart';
import 'agent_memory_management_screen.dart';
import 'image_model_management_screen.dart';
import 'log_viewer_screen.dart';
import 'llm_provider_management_screen.dart';
import '../widgets/common/library_app_bar.dart';
import '../widgets/common/confirm_dialog.dart';
import '../services/app_update_service.dart';
import '../services/app_update_result.dart';
import '../services/backup_service.dart';
import '../services/logger_service.dart';
import '../widgets/app_update_dialog.dart';
import '../utils/toast_utils.dart';
import '../core/providers/ui_providers.dart';
import '../core/providers/theme_provider.dart';
import '../core/providers/llm_providers_provider.dart';
import '../core/providers/database_providers.dart';
import '../core/theme/app_colors.dart';
import '../widgets/theme_mode_dialog.dart';
import '../core/providers/reader_settings_state.dart';
import '../models/reader_display_settings.dart';
import '../widgets/reader/reader_settings_sheet.dart';
import '../widgets/settings/settings_section.dart';
import '../widgets/settings/settings_sections.dart';
import '../widgets/settings/settings_tiles.dart';

/// 文件选择/保存封装，生产使用现有 file_picker；组件测试可替换。
class BackupFilePicker {
  Future<String?> pickForExport({required Uint8List bytes}) {
    final stamp =
        DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
    return FilePicker.saveFile(
      dialogTitle: '导出随心阅读备份',
      fileName: 'Whimread_$stamp.whimread',
      type: FileType.custom,
      allowedExtensions: const ['whimread'],
      bytes: bytes,
      lockParentWindow: true,
    );
  }

  Future<String?> pickForImport() async {
    final result = await FilePicker.pickFiles(
      dialogTitle: '选择随心阅读备份',
      type: FileType.custom,
      allowedExtensions: const ['whimread'],
      lockParentWindow: true,
    );
    return result?.files.single.path;
  }
}

final backupFilePickerProvider =
    Provider<BackupFilePicker>((ref) => BackupFilePicker());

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
  bool _isBackingUp = false;
  bool _isRestoring = false;

  bool get _isBackupBusy => _isBackingUp || _isRestoring;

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
      final previewEnabled = await AppUpdateService.isPreviewChannelEnabled();

      final result = await updateService.checkForUpdateDetailed(
        forceCheck: true,
        includePrerelease: previewEnabled,
      );

      if (!mounted) return;

      setState(() {
        _isCheckingUpdate = false;
      });

      switch (result) {
        case AppUpdateAvailable():
          final currentInfo = await PackageInfo.fromPlatform();
          final isNewVersion = updateService.hasNewVersion(
            currentInfo.version,
            result.version.version,
          );
          if (mounted) {
            await showAppUpdateDialog(
              context,
              version: result.version,
              updateService: updateService,
              isNewVersion: isNewVersion,
            );
          }
        case AppUpdateUpToDate():
          if (mounted) ToastUtils.show('当前已是最新版本');
        case AppUpdateCheckFailed():
          if (mounted) ToastUtils.showError(result.reason);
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
          // ── 阅读组 ───────────────────────────────────────────
          _buildReadingSection(),
          // ── 数据组 ────────────────────────────────────────────
          _buildDataSection(),
          // ── 诊断组 ────────────────────────────────────────────
          const SettingsDiagnosticsSection(),
          // ── 新手组 ────────────────────────────────────────────
          const SettingsOnboardingSection(),
          // ── 关于组 ────────────────────────────────────────────
          SettingsAboutSection(
            packageInfo: _packageInfo,
            isCheckingUpdate: _isCheckingUpdate,
            isPreviewChannel: _isPreviewChannel,
            onCheckUpdate: _checkForUpdate,
            onPreviewChanged: _handlePreviewChannelChanged,
          ),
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
    return SettingsSection(
      icon: Icons.auto_awesome_outlined,
      title: 'AI',
      accentColor: appColors.agentAccent,
      subtitle: '供应商 · 智能助手 · 主题偏好',
      children: [
        SettingsNavTile(
          icon: Icons.power_outlined,
          iconColor: appColors.agentAccent,
          title: const Text('AI 供应商'),
          subtitle: Text(_providerSubtitle(ref.watch(llmProvidersProvider))),
          onTap: () => _pushScreen(const LlmProviderManagementScreen()),
        ),
        SettingsNavTile(
          icon: Icons.label_outline,
          iconColor: appColors.agentAccent,
          title: const Text('写作技巧管理'),
          subtitle: const Text('管理 AI 写作的技巧分类和 Prompt 文本'),
          onTap: () => _pushScreen(const PromptTagManagementScreen()),
        ),
        SettingsImageModelTile(
          accentColor: appColors.agentAccent,
          onTap: () => _pushScreen(const ImageModelManagementScreen()),
        ),
        SettingsNavTile(
          icon: Icons.psychology_outlined,
          iconColor: appColors.agentAccent,
          title: const Text('Agent 记忆管理'),
          subtitle: const Text('查看和管理 Agent 各场景的经验记忆'),
          onTap: () => _pushScreen(const AgentMemoryManagementScreen()),
        ),
        SettingsThemeModeTile(
          accentColor: appColors.agentAccent,
          themeAsync: themeAsync,
          onTap: () => ThemeModeDialog.show(context, ref),
        ),
      ],
    );
  }

  /// 「阅读」分组：所有书籍共用的排版、翻页与背景偏好。
  Widget _buildReadingSection() {
    final appColors = context.appColors;
    return SettingsSection(
      icon: Icons.chrome_reader_mode_outlined,
      title: '阅读',
      accentColor: appColors.info,
      subtitle: '全局排版 · 翻页方式 · 阅读背景',
      children: [
        ListTile(
          leading: Icon(Icons.text_fields_rounded, color: appColors.info),
          title: const Text('阅读设置'),
          subtitle: const Text('所有书籍统一生效，阅读进度仍按书记忆'),
          trailing: const Icon(Icons.arrow_forward_ios),
          onTap: _openReaderSettings,
        ),
      ],
    );
  }

  Future<void> _openReaderSettings() async {
    final notifier = ref.read(readerSettingsStateNotifierProvider.notifier);
    await showReaderSettingsSheet(
      context: context,
      settings:
          ref.read(readerSettingsStateNotifierProvider).valueOrNull?.display ??
              const ReaderDisplaySettings(),
      onChanged: notifier.updateDisplaySettings,
      onReset: () async {
        await notifier.reset();
        return ref
                .read(readerSettingsStateNotifierProvider)
                .valueOrNull
                ?.display ??
            const ReaderDisplaySettings();
      },
      scrollSpeed: ref
              .read(readerSettingsStateNotifierProvider)
              .valueOrNull
              ?.scrollSpeed ??
          1.0,
      textBrightness: ref
              .read(readerSettingsStateNotifierProvider)
              .valueOrNull
              ?.textBrightness ??
          1.0,
      onScrollSpeedChanged: notifier.setScrollSpeed,
      onTextBrightnessChanged: notifier.setTextBrightness,
    );
  }

  /// 「数据」分组：备份与恢复 / 数据库修复 / 应用日志
  Widget _buildDataSection() {
    final appColors = context.appColors;
    return SettingsSection(
      icon: Icons.storage_outlined,
      title: '数据',
      accentColor: appColors.success,
      subtitle: '备份恢复 · 数据库 · 应用日志',
      children: [
        SettingsBackupTile(
          accentColor: appColors.success,
          isBackingUp: _isBackingUp,
          isRestoring: _isRestoring,
          onTap: _showBackupActions,
        ),
        SettingsRepairDatabaseTile(
          accentColor: appColors.success,
          isRepairing: _isRepairing,
          isBackupBusy: _isBackupBusy,
          onTap: _handleRepairDatabase,
        ),
        SettingsNavTile(
          icon: Icons.bug_report_outlined,
          iconColor: appColors.success,
          title: const Text('应用日志'),
          subtitle: const Text('查看、复制或清空应用日志'),
          onTap: () => _pushScreen(const LogViewerScreen()),
        ),
      ],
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
    return ConfirmDialog.show(
      context,
      title: '⚠️ 开启预览版通道',
      message: '预览版极不稳定，可能存在崩溃、数据丢失等问题，强烈不建议开启。\n\n'
          '仅建议开发者和测试人员在专用设备上使用。\n\n'
          '确定要继续开启吗？',
      confirmText: '确认开启',
      confirmColor: context.appColors.warning,
      icon: Icons.warning_amber_rounded,
    );
  }

  /// 展示备份操作面板。文件选择器取消时给出明确但不打扰的提示。
  Future<void> _showBackupActions() async {
    final appColors = context.appColors;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading:
                  Icon(Icons.file_upload_outlined, color: appColors.success),
              title: const Text('导出备份'),
              subtitle: const Text('保存为 .whimread 文件，不包含 API Key、日志和媒体文件'),
              onTap: () => Navigator.pop(sheetContext, 'export'),
            ),
            const Divider(height: 0),
            ListTile(
              leading: Icon(Icons.restore_outlined, color: appColors.warning),
              title: const Text('从文件恢复'),
              subtitle: const Text('替换当前书架与白名单偏好，并自动保留回滚副本'),
              onTap: () => Navigator.pop(sheetContext, 'restore'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'export') {
      await _handleExportBackup();
    } else {
      await _handleRestoreBackup();
    }
  }

  Future<void> _handleExportBackup() async {
    setState(() => _isBackingUp = true);
    try {
      final package = await ref.read(backupServiceProvider).createBackup();
      if (!mounted) return;
      final path = await ref
          .read(backupFilePickerProvider)
          .pickForExport(bytes: package.bytes);
      if (!mounted) return;
      if (path == null || path.isEmpty) {
        ToastUtils.show(kIsWeb ? '备份文件已开始下载' : '已取消导出备份');
        return;
      }
      final pluginWritesFile = kIsWeb ||
          defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS;
      final savedPath = pluginWritesFile
          ? path
          : (await ref
                  .read(backupServiceProvider)
                  .writeBackupPackage(package, path))
              .filePath;
      if (!mounted) return;
      ToastUtils.showSuccess('备份已导出：$savedPath');
    } on BackupException catch (e) {
      if (mounted) ToastUtils.showError(e.message);
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '导出备份失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['backup', 'export', 'failed'],
      );
      if (mounted) ToastUtils.showError('导出备份失败，请检查存储空间后重试');
    } finally {
      if (mounted) setState(() => _isBackingUp = false);
    }
  }

  Future<void> _handleRestoreBackup() async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: '确认恢复备份？',
      message: '恢复将用备份中的书架、章节、角色等数据库数据替换当前数据，并恢复白名单偏好。\n\n'
          'API Key、日志和媒体文件不会被恢复。章节缓存属于数据库，会随书架一起备份。系统会自动保留恢复前数据库副本，恢复失败也会自动回滚。',
      confirmText: '选择备份并恢复',
      cancelText: '取消',
      icon: Icons.restore,
      isDangerous: true,
      barrierDismissible: false,
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isRestoring = true);
    try {
      final path = await ref.read(backupFilePickerProvider).pickForImport();
      if (!mounted) return;
      if (path == null || path.isEmpty) {
        ToastUtils.show('已取消恢复备份');
        return;
      }
      final result = await ref.read(backupServiceProvider).restoreBackup(path);
      if (!mounted) return;
      ToastUtils.showSuccess('恢复完成，回滚副本：${result.rollbackPath}。应用正在重启…');
      ref.read(applicationRestartProvider)();
    } on BackupException catch (e) {
      if (mounted) ToastUtils.showError(e.message);
    } catch (e, stackTrace) {
      LoggerService.instance.e(
        '恢复备份失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['backup', 'restore', 'failed'],
      );
      if (mounted) ToastUtils.showError('恢复备份失败，请重试或联系开发者');
    } finally {
      if (mounted) setState(() => _isRestoring = false);
    }
  }

  /// 处理数据库修复
  Future<void> _handleRepairDatabase() async {
    final confirmed = await _showRepairDatabaseConfirmDialog();
    if (confirmed != true) return;

    setState(() {
      _isRepairing = true;
    });

    try {
      await ref.read(databaseRepairServiceProvider).repair();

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
    return ConfirmDialog.show(
      context,
      title: '修复数据库',
      message: '将重新执行所有数据库迁移，补全缺失的表和列。\n此操作不会删除现有数据。',
      confirmText: '确认修复',
      icon: Icons.build_circle_outlined,
    );
  }
}
