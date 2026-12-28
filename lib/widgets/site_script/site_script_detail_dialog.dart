import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../models/site_script.dart';

/// 脚本详情查看对话框
class SiteScriptDetailDialog extends StatefulWidget {
  final SiteScript script;

  const SiteScriptDetailDialog({super.key, required this.script});

  @override
  State<SiteScriptDetailDialog> createState() => _SiteScriptDetailDialogState();
}

class _SiteScriptDetailDialogState extends State<SiteScriptDetailDialog>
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
