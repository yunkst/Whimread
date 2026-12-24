import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/theme/log_level_colors.dart';
import '../../services/logger_service.dart';

/// 日志加载失败与重试入口。
class LogViewerErrorView extends StatelessWidget {
  final Object error;
  final VoidCallback onRetry;

  const LogViewerErrorView({
    super.key,
    required this.error,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline,
                size: 48, color: Theme.of(context).colorScheme.error),
            const SizedBox(height: 12),
            const Text('日志加载失败'),
            const SizedBox(height: 8),
            Text('$error', textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 空日志/无匹配结果占位视图，提供下一步操作。
class LogViewerEmptyView extends StatelessWidget {
  final bool hasFilter;
  final VoidCallback onClearFilters;
  final VoidCallback onRefresh;

  const LogViewerEmptyView({
    super.key,
    required this.hasFilter,
    required this.onClearFilters,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasFilter ? Icons.search_off : Icons.bug_report_outlined,
              size: 64,
              color: context.appColors.inkSoft.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 16),
            Text(
              hasFilter ? '没有匹配的日志' : '暂无日志',
              style: AppTypography.bodyProse.copyWith(
                fontSize: 16,
                color: context.appColors.inkSoft,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              hasFilter ? '试试更换级别、分类或搜索关键词。' : '使用应用产生日志后，可在这里查看或导出问题报告。',
              textAlign: TextAlign.center,
              style:
                  TextStyle(fontSize: 12.5, color: context.appColors.inkSoft),
            ),
            const SizedBox(height: 16),
            if (hasFilter)
              FilledButton(onPressed: onClearFilters, child: const Text('清除筛选'))
            else
              OutlinedButton.icon(
                onPressed: onRefresh,
                icon: const Icon(Icons.refresh),
                label: const Text('刷新'),
              ),
          ],
        ),
      ),
    );
  }
}

/// 日志列表：按时间倒序（最新在最上方）。数据与回调由 Screen 提供。
class LogViewerLogList extends StatelessWidget {
  final List<LogEntry> logs;
  final ValueChanged<LogEntry> onOpenLog;
  final ValueChanged<LogEntry> onOpenStackTrace;

  const LogViewerLogList({
    super.key,
    required this.logs,
    required this.onOpenLog,
    required this.onOpenStackTrace,
  });

  @override
  Widget build(BuildContext context) {
    if (logs.isEmpty) {
      return LogViewerEmptyView(
        hasFilter: false,
        onClearFilters: () {},
        onRefresh: () {},
      );
    }
    return ListView.builder(
      key: const PageStorageKey('log-viewer-scroll'),
      itemCount: logs.length,
      reverse: true,
      itemBuilder: (context, index) {
        final log = logs[logs.length - 1 - index];
        return RepaintBoundary(
          child: LogViewerLogCard(
            log: log,
            onTap: () => onOpenLog(log),
            onStackTrace: () => onOpenStackTrace(log),
          ),
        );
      },
    );
  }
}

/// 单条日志卡片；完整消息与堆栈仍通过 Screen 的详情弹窗查看。
class LogViewerLogCard extends StatelessWidget {
  final LogEntry log;
  final VoidCallback onTap;
  final VoidCallback onStackTrace;

  const LogViewerLogCard({
    super.key,
    required this.log,
    required this.onTap,
    required this.onStackTrace,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: ListTile(
        dense: true,
        leading: Icon(
          log.level.icon,
          size: 18,
          color: LogLevelColors.levelColor(log.level, context.appColors),
        ),
        title: _buildTitle(context),
        subtitle: _buildSubtitle(context),
        onTap: onTap,
        trailing: const Icon(Icons.chevron_right, size: 18),
      ),
    );
  }

  Widget _buildTitle(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          log.message,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 12,
            fontFamily: 'monospace',
          ),
        ),
        Wrap(
          spacing: 4,
          children: [
            Chip(
              label: Text(
                log.category.label,
                style: theme.textTheme.bodySmall,
              ),
              backgroundColor: LogLevelColors.categoryColor(log.category)
                  .withValues(alpha: 0.2),
              padding: EdgeInsets.zero,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
            ...log.tags.map((tag) => Chip(
                  label: Text(
                    tag,
                    style: theme.textTheme.bodySmall,
                  ),
                  backgroundColor:
                      theme.colorScheme.onSurface.withValues(alpha: 0.1),
                  padding: EdgeInsets.zero,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                )),
          ],
        ),
      ],
    );
  }

  Widget _buildSubtitle(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          LoggerService.formatTimestamp(log.timestamp),
          style: theme.textTheme.bodySmall!.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
          ),
        ),
        if (log.stackTrace != null && log.stackTrace!.isNotEmpty)
          InkWell(
            onTap: onStackTrace,
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '查看堆栈信息',
                style: theme.textTheme.bodySmall!.copyWith(
                  color: theme.colorScheme.primary,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
