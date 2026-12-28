import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../controllers/site_script_verification_controller.dart';
import '../../core/providers/ocr_providers.dart';
import '../../core/providers/webview_providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../models/site_script.dart';
import '../../services/novel_agent/scenarios/webview_js_executor.dart';

/// 验证：弹出 URL 输入框
void showSiteScriptVerifyConfirm(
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
            if (!context.mounted) return;
            await runSiteScriptVerification(context, ref, script, url);
          },
          child: const Text('运行'),
        ),
      ],
    ),
  ).whenComplete(urlController.dispose);
}

/// 执行验证：注入 URL → 在 WebView 中执行脚本 → 展示结果
Future<void> runSiteScriptVerification(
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

  var loadingClosed = false;
  void closeLoading() {
    if (loadingClosed || !context.mounted) return;
    loadingClosed = true;
    Navigator.pop(context);
  }

  try {
    if (controller == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('WebView 尚未初始化')),
      );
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

    if (scriptType == null) return;

    final scriptCode = scriptType == 'chapter_list_js'
        ? script.chapterListJs
        : script.chapterContentJs;

    if (scriptCode.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('该脚本为空')),
      );
      return;
    }

    // 校验脚本规范（与正式提取路径一致：必须含 {{URL}} 占位符等）
    final validationError = WebViewJsExecutor.validateScript(scriptCode);
    if (validationError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('脚本校验失败: $validationError')),
      );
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

    closeLoading();
    if (!context.mounted) return;

    // 展示结果
    await showSiteScriptVerifyResultDialog(
      context,
      ref,
      script,
      scriptType,
      testUrl,
      outcome,
    );
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('脚本验证失败: $e')),
      );
    }
  } finally {
    closeLoading();
  }
}

/// 展示验证结果
Future<void> showSiteScriptVerifyResultDialog(
  BuildContext context,
  WidgetRef ref,
  SiteScript script,
  String scriptType,
  String testUrl,
  VerifyOutcome outcome,
) async {
  final success = outcome.success;
  if (success) {
    try {
      await ref.read(siteScriptListProvider.notifier).verifyScript(script.id);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保存验证结果失败: $e')),
      );
      return;
    }
  }

  if (!context.mounted) return;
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

  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Row(
        children: [
          Icon(
            success ? Icons.check_circle : Icons.error,
            color:
                success ? context.appColors.success : context.appColors.error,
            size: 22,
          ),
          const SizedBox(width: 8),
          Text(success ? '执行成功' : '执行失败'),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildResultRow(context, '脚本类型',
                scriptType == 'chapter_list_js' ? '目录脚本' : '内容脚本'),
            _buildResultRow(context, '测试 URL', testUrl),
            if (needsOcr) _buildResultRow(context, 'OCR 标识', '是（字体反爬）'),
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
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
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
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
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
