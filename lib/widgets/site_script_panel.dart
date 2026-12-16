/// 站点脚本管理面板
///
/// 以 BottomSheet 形式展示所有已保存的提取脚本，
/// 支持查看详情、验证和删除操作。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import '../core/providers/webview_providers.dart';
import '../core/providers/ocr_providers.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../models/site_script.dart';
import '../services/novel_agent/scenarios/webview_js_executor.dart';
import '../controllers/site_script_verification_controller.dart';
import 'common/bottom_sheet_header.dart';
import 'empty_states/empty_state_view.dart';

/// 脚本管理面板（通过 showModalBottomSheet 弹出）
class SiteScriptPanel extends ConsumerWidget {
  const SiteScriptPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scriptsAsync = ref.watch(siteScriptListProvider);

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.6,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          BottomSheetHeader(
            icon: Icons.code,
            title: '脚本管理',
            titleStyle: AppTypography.novelTitle.copyWith(
              fontSize: 16,
              color: Theme.of(context).colorScheme.onSurface,
            ),
            trailing: Text(
              '${scriptsAsync.valueOrNull?.length ?? 0} 个站点',
              style: AppTypography.metaItalic.copyWith(
                color: context.appColors.inkSoft,
              ),
            ),
          ),
          // 列表区域
          Flexible(
            child: scriptsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.error_outline,
                        size: 40, color: context.appColors.error),
                    const SizedBox(height: 8),
                    Text('加载失败: $error'),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () =>
                          ref.read(siteScriptListProvider.notifier).refresh(),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
              data: (scripts) {
                if (scripts.isEmpty) {
                  return _buildEmptyState(context);
                }
                return ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: scripts.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    return _ScriptCard(script: scripts[index]);
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return const EmptyStateView(
      icon: Icons.code_off,
      title: '暂无提取脚本',
      subtitle: 'AI 生成脚本后会自动出现在这里',
    );
  }

}

/// 单个脚本卡片
class _ScriptCard extends ConsumerWidget {
  final SiteScript script;

  const _ScriptCard({required this.script});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final appColors = context.appColors;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 域名行
          Row(
            children: [
              Icon(Icons.language, size: 16, color: colorScheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  script.displayName.isNotEmpty
                      ? script.displayName
                      : script.domain,
                  style: AppTypography.novelTitle.copyWith(
                    fontSize: 14,
                    color: colorScheme.onSurface,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (script.isVerified)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: appColors.successContainer,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '已验证',
                    style: TextStyle(
                      fontSize: 12,
                      color: appColors.onSuccessContainer,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          // 显示名（与域名不同时展示，便于了解书架 Tab 名称来源）
          if (script.displayName.isNotEmpty && script.displayName != script.domain)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                '站点：${script.domain}',
                style: AppTypography.metaItalic.copyWith(
                  fontSize: 11,
                  color: context.appColors.inkSoft,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          // 脚本槽位状态 + 来源标签
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              _buildScriptChip(
                context,
                '目录脚本',
                script.hasChapterListJs,
              ),
              _buildScriptChip(
                context,
                '内容脚本',
                script.hasChapterContentJs,
              ),
              if (!script.isEnabled)
                _buildScriptChip(context, '已停用', false,
                    color: context.appColors.error),
            ],
          ),
      const SizedBox(height: 4),
      // 使用统计
      Text(
        '使用 ${script.useCount} 次 · ${_formatDate(script.createdAtDateTime)}',
        style: AppTypography.metaItalic.copyWith(
          fontSize: 11,
          color: context.appColors.inkSoft,
        ),
      ),
      const SizedBox(height: 8),
      // 操作按钮
      Wrap(
        alignment: WrapAlignment.end,
        spacing: 4,
        runSpacing: 4,
        children: [
          _buildActionButton(
            context,
            icon: Icons.visibility_outlined,
            label: '查看',
            onTap: () => _showViewDialog(context, script),
          ),
          _buildActionButton(
            context,
            icon: Icons.edit_outlined,
            label: '改名',
            onTap: () => _showRenameDialog(context, ref, script),
          ),
          _buildActionButton(
            context,
            icon: Icons.check_circle_outline,
            label: '验证',
            onTap: () => _showVerifyConfirm(context, ref, script),
          ),
          _buildActionButton(
            context,
            icon: script.isEnabled
                ? Icons.toggle_on_outlined
                : Icons.toggle_off_outlined,
            label: script.isEnabled ? '停用' : '启用',
            onTap: () async {
              await ref
                  .read(siteScriptListProvider.notifier)
                  .setScriptEnabled(script.id, !script.isEnabled);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(script.isEnabled ? '已停用脚本' : '已启用脚本'),
                    duration: const Duration(seconds: 1),
                  ),
                );
              }
            },
          ),
          _buildActionButton(
            context,
            icon: Icons.delete_outline,
            label: '删除',
            color: appColors.error,
            onTap: () => _showDeleteConfirm(context, ref, script),
          ),
        ],
      ),
    ],
  ),
);
}

  Widget _buildScriptChip(
      BuildContext context, String label, bool hasScript,
      {Color? color}) {
    final appColors = context.appColors;
    final colorScheme = Theme.of(context).colorScheme;
    final effectiveColor = color ??
        (hasScript ? appColors.success : colorScheme.outline);
    final effectiveContainer = color != null
        ? color.withValues(alpha: 0.12)
        : hasScript
            ? appColors.successContainer
            : colorScheme.surfaceContainerHighest;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: effectiveContainer,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: effectiveColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            color != null
                ? Icons.circle
                : (hasScript ? Icons.check : Icons.close),
            size: color != null ? 6 : 12,
            color: effectiveColor,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              color: color != null
                  ? effectiveColor
                  : hasScript
                      ? appColors.onSuccessContainer
                      : colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
  }) {
    final effectiveColor = color ?? Theme.of(context).colorScheme.primary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: effectiveColor),
            const SizedBox(width: 3),
            Text(
              label,
              style: TextStyle(fontSize: 12, color: effectiveColor),
            ),
          ],
        ),
      ),
    );
  }

  /// 查看脚本详情对话框
  void _showViewDialog(BuildContext context, SiteScript script) {
    showDialog(
      context: context,
      builder: (ctx) => _ScriptDetailDialog(script: script),
    );
  }

  /// 改名对话框：编辑站点显示名（书架 Tab 优先展示；清空则回退域名）
  void _showRenameDialog(
      BuildContext context, WidgetRef ref, SiteScript script) {
    final controller = TextEditingController(text: script.displayName);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名站点'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '域名: ${script.domain}',
              style: AppTypography.novelTitle.copyWith(
                fontSize: 14,
                color: context.appColors.ink,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              maxLength: 50,
              decoration: const InputDecoration(
                labelText: '站点显示名',
                hintText: '书架 Tab 显示的名字',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              style: const TextStyle(fontSize: 14),
              autofocus: true,
            ),
            const SizedBox(height: 8),
            Text(
              '留空则显示域名。此名字也会显示在书架的站点 Tab 上。',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              ref
                  .read(siteScriptListProvider.notifier)
                  .renameScript(script.id, controller.text.trim());
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  /// 验证：弹出 URL 输入框
  void _showVerifyConfirm(
      BuildContext context, WidgetRef ref, SiteScript script) {
    final currentUrl = ref.read(webviewCurrentUrlProvider);
    final defaultUrl = currentUrl.isNotEmpty && currentUrl != 'https://so.com'
        ? currentUrl
        : script.sampleUrl;
    final urlController = TextEditingController(text: defaultUrl);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('验证脚本'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '域名: ${script.domain}',
              style: AppTypography.novelTitle.copyWith(
                fontSize: 14,
                color: context.appColors.ink,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '输入要验证的页面 URL（脚本中的 {{URL}} 将被替换为该 URL）:',
              style: AppTypography.bodyProse.copyWith(
                fontSize: 12,
                color: context.appColors.inkSoft,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: urlController,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                isDense: true,
                hintText: 'https://example.com/book/123',
                hintStyle: TextStyle(fontSize: 12),
              ),
              style: const TextStyle(fontSize: 14),
              autofocus: true,
            ),
            const SizedBox(height: 8),
            Text(
              '提示：目录脚本填章节列表页 URL；内容脚本填章节内容页 URL。',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              final url = urlController.text.trim();
              if (url.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('URL 不能为空')),
                );
                return;
              }
              Navigator.pop(ctx);
              await _runVerification(context, ref, script, url);
            },
            child: const Text('运行'),
          ),
        ],
      ),
    ).whenComplete(urlController.dispose);
  }

  /// 执行验证：注入 URL → 在 WebView 中执行脚本 → 展示结果
  Future<void> _runVerification(
    BuildContext context,
    WidgetRef ref,
    SiteScript script,
    String testUrl,
  ) async {
    // 读取 WebView controller
    final controller = ref.read(webviewControllerProvider);

    // 弹出加载对话框
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const AlertDialog(
        content: SizedBox(
          height: 80,
          child: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 16),
              Text('正在执行脚本...'),
            ],
          ),
        ),
      ),
    );

    if (controller == null) {
      if (context.mounted) Navigator.pop(context);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('WebView 尚未初始化')),
        );
      }
      return;
    }

    // 让用户选择要验证哪种脚本
    final scriptType = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('选择要验证的脚本'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'chapter_list_js'),
            child: const Text('目录提取脚本'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'chapter_content_js'),
            child: const Text('内容提取脚本'),
          ),
        ],
      ),
    );

    if (scriptType == null) {
      if (context.mounted) Navigator.pop(context);
      return;
    }

    final scriptCode = scriptType == 'chapter_list_js'
        ? script.chapterListJs
        : script.chapterContentJs;

    if (scriptCode.isEmpty) {
      if (context.mounted) Navigator.pop(context); // 关闭加载框
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('该脚本为空')),
        );
      }
      return;
    }

    // 校验脚本规范（与正式提取路径一致：必须含 {{URL}} 占位符等）
    final validationError = WebViewJsExecutor.validateScript(scriptCode);
    if (validationError != null) {
      if (context.mounted) Navigator.pop(context); // 关闭加载框
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('脚本校验失败: $validationError')),
        );
      }
      return;
    }

    // 业务管线委托 [ScriptVerificationController]（执行 + 日志 + PUA
    // 实测判定 + OCR 还原 + 指标），本 Widget 只负责对话框编排。
    final outcome = await ScriptVerificationController(
      resolvePredictor: () => ref.read(ocrPredictorProvider.future),
    ).verify(
      controller: controller,
      script: script,
      scriptType: scriptType,
      testUrl: testUrl,
      scriptCode: scriptCode,
    );

    if (context.mounted) Navigator.pop(context); // 关闭加载框

    if (!context.mounted) return;

    // 展示结果
    _showVerifyResultDialog(
      context,
      ref,
      script,
      scriptType,
      testUrl,
      outcome,
    );
  }

  /// 展示验证结果
  void _showVerifyResultDialog(
    BuildContext context,
    WidgetRef ref,
    SiteScript script,
    String scriptType,
    String testUrl,
    VerifyOutcome outcome,
  ) {
    final success = outcome.success;
    final ocrSuccess = outcome.ocrSuccess;
    final resultStr = outcome.resultStr;
    final errorMsg = outcome.errorMsg;
    final needsOcr = outcome.needsOcr;
    // OCR 还原文本：ocrSuccess 蕴含非空，但跨 getter 判空不可提升 →
    // 就地再判一次供类型提升
    final ocrRestoredText = ocrSuccess ? outcome.ocrRestoredText! : null;
    final readableRatio = ocrSuccess ? outcome.readableRatio : null;
    final decodedRatio = ocrSuccess ? outcome.decodedRatio : null;
    final ocrError = outcome.ocrError;

    if (success) {
      ref.read(siteScriptListProvider.notifier).verifyScript(script.id);
    }

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(
              success ? Icons.check_circle : Icons.error,
              color: success
                  ? context.appColors.success
                  : context.appColors.error,
              size: 22,
            ),
            const SizedBox(width: 8),
            Text(success ? '执行成功' : '执行失败'),
          ],
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildResultRow(context, '脚本类型',
                  scriptType == 'chapter_list_js' ? '目录脚本' : '内容脚本'),
              _buildResultRow(context, '测试 URL', testUrl),
              if (needsOcr)
                _buildResultRow(context, 'OCR 标识', '是（字体反爬）'),
              if (errorMsg != null)
                _buildResultRow(context, '错误信息', errorMsg,
                    color: context.appColors.error),
              if (ocrError != null)
                _buildResultRow(context, 'OCR 警告', ocrError,
                    color: context.appColors.warning),
              if (ocrSuccess) ...[
                const SizedBox(height: 4),
                Text(
                  'OCR 还原结果:',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.all(8),
                  constraints: const BoxConstraints(maxHeight: 160),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: context.appColors.success.withValues(alpha: 0.5),
                    ),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      ocrRestoredText!, // ocrSuccess 分支内必非空
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '可读性: ${(readableRatio! * 100).toStringAsFixed(1)}%  |  '
                  'PUA 解码率: ${(decodedRatio! * 100).toStringAsFixed(1)}%',
                  style: TextStyle(
                    fontSize: 11,
                    color: readableRatio >= 0.75
                        ? context.appColors.success
                        : context.appColors.warning,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (resultStr != null) ...[
                const SizedBox(height: 4),
                Text(
                  '原始返回:',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.all(8),
                  constraints: const BoxConstraints(maxHeight: 200),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      _formatResult(resultStr),
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: resultStr ?? errorMsg ?? ''));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('已复制到剪贴板'),
                  duration: Duration(seconds: 1),
                ),
              );
            },
            child: const Text('复制结果'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Widget _buildResultRow(BuildContext context, String label, String value,
      {Color? color}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              color: color,
            ),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  /// 格式化结果：尝试解析为 JSON 后美化
  String _formatResult(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return const JsonEncoder.withIndent('  ').convert(decoded);
    } catch (_) {
      return raw;
    }
  }

  /// 删除确认对话框
  void _showDeleteConfirm(
      BuildContext context, WidgetRef ref, SiteScript script) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除脚本'),
        content: Text(
          '确定要删除 ${script.domain} 的提取脚本吗？\n\n'
          '此操作不可撤销。',
          style: const TextStyle(fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: context.appColors.error),
            onPressed: () {
              Navigator.pop(ctx);
              ref
                  .read(siteScriptListProvider.notifier)
                  .deleteScript(script.id);
            },
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

}

/// 脚本详情查看对话框
class _ScriptDetailDialog extends StatefulWidget {
  final SiteScript script;

  const _ScriptDetailDialog({required this.script});

  @override
  State<_ScriptDetailDialog> createState() => _ScriptDetailDialogState();
}

class _ScriptDetailDialogState extends State<_ScriptDetailDialog>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final script = widget.script;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 500),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 标题
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Row(
                children: [
                  const Icon(Icons.code, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      script.domain,
                      style: AppTypography.novelTitle.copyWith(
                        fontSize: 16,
                        color: context.appColors.ink,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => Navigator.pop(context),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
            ),
            // Tab 切换
            TabBar(
              controller: _tabController,
              labelStyle: const TextStyle(fontSize: 14),
              tabs: const [
                Tab(text: '目录脚本'),
                Tab(text: '内容脚本'),
              ],
            ),
            // 代码区域
            Flexible(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildCodeView(script.chapterListJs, '目录脚本'),
                  _buildCodeView(script.chapterContentJs, '内容脚本'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCodeView(String code, String type) {
    if (code.isEmpty) {
      return Center(
        child: Text(
          '$type 为空',
          style: AppTypography.metaItalic.copyWith(
            fontSize: 14,
            color: context.appColors.inkSoft,
          ),
        ),
      );
    }
    return Stack(
      children: [
        SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: SelectableText(
            code,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              height: 1.5,
            ),
          ),
        ),
        Positioned(
          right: 8,
          bottom: 8,
          child: IconButton.filled(
            icon: const Icon(Icons.copy, size: 16),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: code));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('已复制到剪贴板'),
                  duration: Duration(seconds: 1),
                ),
              );
            },
            style: IconButton.styleFrom(
              minimumSize: const Size(36, 36),
            ),
          ),
        ),
      ],
    );
  }
}
