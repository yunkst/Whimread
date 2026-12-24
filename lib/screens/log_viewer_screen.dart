import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/providers/service_providers.dart';
import '../services/bug_report_service.dart';
import '../services/logger_service.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/log_level_colors.dart';
import '../utils/toast_utils.dart';
import '../widgets/common/common_widgets.dart';
import '../widgets/common/library_app_bar.dart';
import '../widgets/log_viewer/log_viewer_content.dart';
import '../widgets/log_viewer/log_viewer_toolbar.dart';

/// 日志查看页面
///
/// 提供应用日志的查看、过滤、搜索、导出和清空功能。
/// 日志按时间倒序显示（最新日志在最上方），支持按级别、分类过滤和关键词搜索。
class LogViewerScreen extends ConsumerStatefulWidget {
  const LogViewerScreen({super.key});

  @override
  ConsumerState<LogViewerScreen> createState() => _LogViewerScreenState();
}

class _LogViewerScreenState extends ConsumerState<LogViewerScreen> {
  /// 当前选择的日志级别过滤器
  LogLevel? _selectedLevel;

  /// 当前选择的日志分类过滤器
  LogCategory? _selectedCategory;

  /// 搜索关键词
  String _searchQuery = '';

  /// 内存日志快照；新增日志时只过滤增量，不重滤全量。
  List<LogEntry> _allLogs = const [];
  List<LogEntry> _displayedLogs = const [];
  bool _isLoading = true;
  Object? _loadError;
  Timer? _refreshDebounce;
  Timer? _filterDebounce;

  /// 是否正在导出
  bool _isExporting = false;

  @override
  void initState() {
    super.initState();
    LoggerService.logChangeNotifier.addListener(_onLogChanged);
    _reloadLogs();
  }

  @override
  void dispose() {
    _refreshDebounce?.cancel();
    _filterDebounce?.cancel();
    LoggerService.logChangeNotifier.removeListener(_onLogChanged);
    super.dispose();
  }

  /// 高频日志按帧节流；存储读取与过滤均不在 setState 闭包内执行。
  void _onLogChanged() {
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(const Duration(milliseconds: 32), _syncLogs);
  }

  LogEntry? _lastFilteredLog;
  LogLevel? _lastLevel;
  LogCategory? _lastCategory;
  String _lastQuery = '';

  bool _matches(LogEntry log) {
    if (_selectedLevel != null && log.level != _selectedLevel) return false;
    if (_selectedCategory != null && log.category != _selectedCategory) {
      return false;
    }
    final query = _searchQuery.trim().toLowerCase();
    if (query.isEmpty) return true;
    return log.message.toLowerCase().contains(query) ||
        log.tags.any((tag) => tag.toLowerCase().contains(query));
  }

  /// 仅追加匹配的新日志；清空、队列淘汰或快照不连续时安全回退全量过滤。
  void _syncLogs() {
    if (!mounted) return;
    try {
      final logs = ref.read(loggerServiceProvider).getLogs();
      List<LogEntry>? next;
      final filterUnchanged = _lastLevel == _selectedLevel &&
          _lastCategory == _selectedCategory &&
          _lastQuery == _searchQuery;
      final canAppend = filterUnchanged &&
          identical(_displayedLogs.isEmpty ? null : _displayedLogs.last,
              _lastFilteredLog) &&
          _allLogs.isNotEmpty &&
          logs.length >= _allLogs.length &&
          identical(logs.first, _allLogs.first) &&
          identical(logs[_allLogs.length - 1], _allLogs.last);
      var appended = false;
      if (canAppend) {
        // 只处理新增条目；未命中当前筛选时不触发重建。
        final additions = logs.sublist(_allLogs.length).where(_matches);
        if (additions.isNotEmpty) {
          _displayedLogs.addAll(additions);
          appended = true;
        }
      } else {
        next = logs.where(_matches).toList(growable: true);
      }
      _allLogs = logs;
      _lastLevel = _selectedLevel;
      _lastCategory = _selectedCategory;
      _lastQuery = _searchQuery;
      _lastFilteredLog = _displayedLogs.isEmpty ? null : _displayedLogs.last;
      _loadError = null;
      if (_isLoading || (next != null && !_sameLogs(next, _displayedLogs))) {
        setState(() {
          _isLoading = false;
          if (next != null) _displayedLogs = next;
        });
      } else if (canAppend && appended) {
        setState(() {});
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _loadError = e;
        });
      }
    }
  }

  bool _sameLogs(List<LogEntry> a, List<LogEntry> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  Future<void> _reloadLogs() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _loadError = null;
    });
    // 让 loading 至少渲染一帧，再读取快照（保留本地同步存储接口）。
    await Future<void>.delayed(Duration.zero);
    _syncLogs();
  }

  /// 搜索防抖；级别/分类切换立即生效，避免额外等待。
  void _scheduleFilterApply({bool debounce = false}) {
    _filterDebounce?.cancel();
    void apply() {
      if (!mounted) return;
      setState(() {});
      _syncLogs();
    }

    if (debounce) {
      _filterDebounce = Timer(const Duration(milliseconds: 200), apply);
    } else {
      apply();
    }
  }

  void _queueSearch(String value) {
    _searchQuery = value.trim();
    _scheduleFilterApply(debounce: true);
  }

  /// 判断是否有活跃的过滤器
  bool get _hasActiveFilter =>
      _selectedLevel != null ||
      _selectedCategory != null ||
      _searchQuery.isNotEmpty;

  /// 清除所有过滤器
  void _clearFilters() {
    _filterDebounce?.cancel();
    _selectedLevel = null;
    _selectedCategory = null;
    _searchQuery = '';
    _scheduleFilterApply();
  }

  void _selectLevel(LogLevel? level) {
    _selectedLevel = level;
    _scheduleFilterApply();
  }

  void _selectCategory(LogCategory? category) {
    _selectedCategory = category;
    _scheduleFilterApply();
  }

  void _clearLevel() {
    _selectedLevel = null;
    _scheduleFilterApply();
  }

  void _clearCategory() {
    _selectedCategory = null;
    _scheduleFilterApply();
  }

  void _clearSearch() {
    _searchQuery = '';
    _scheduleFilterApply();
  }

  /// 复制所有日志到剪贴板
  ///
  /// 将当前过滤后的所有日志格式化为纯文本后复制到剪贴板。
  void _copyAllLogs() async {
    if (_displayedLogs.isEmpty) {
      ToastUtils.show('暂无日志可复制');
      return;
    }

    final text = _displayedLogs.map((log) {
      final stackTrace = log.stackTrace != null ? '\n${log.stackTrace}' : '';
      return '[${LoggerService.formatTimestamp(log.timestamp)}] [${log.level.label}] [${log.category.label}] ${log.message}$stackTrace';
    }).join('\n\n---\n\n');

    await Clipboard.setData(ClipboardData(text: text));

    if (mounted) {
      ToastUtils.showSuccess('已复制 ${_displayedLogs.length} 条日志到剪贴板');
    }
  }

  /// 导出「问题报告」：通用日志 + 最近 LLM 调用 + 版本/平台 合一文件。
  ///
  /// 落在 App 外部存储专属目录（USB 调试下电脑 adb 可直接 pull），
  /// 是「手机一键导出 → 电脑自动拉取」修复闭环的取证入口。
  Future<void> _exportProblemReport() async {
    try {
      final file = await BugReportService.exportProblemReport();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('问题报告已导出'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('把下面的文件发给开发者即可定位问题：'),
              const SizedBox(height: 8),
              SelectableText(file.path, style: const TextStyle(fontSize: 12)),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: file.path));
                ToastUtils.showSuccess('路径已复制');
              },
              child: const Text('复制路径'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
    } catch (e) {
      ToastUtils.showError('导出问题报告失败: $e');
    }
  }

  /// 导出日志到文件
  ///
  /// 调用 LoggerService.exportToFile 将所有日志导出为文本文件。
  Future<void> _exportLogs() async {
    setState(() {
      _isExporting = true;
    });

    try {
      final file = await ref.read(loggerServiceProvider).exportToFile();
      if (mounted) {
        ToastUtils.showSuccess('日志已导出到: ${file.path}');
      }
    } catch (e) {
      if (mounted) {
        ToastUtils.showError('导出失败: $e');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isExporting = false;
        });
      }
    }
  }

  /// 清空所有日志
  ///
  /// 显示确认对话框，用户确认后清空所有日志。
  Future<void> _clearLogs() async {
    if (_displayedLogs.isEmpty) {
      ToastUtils.show('日志已为空');
      return;
    }

    final confirmed = await ConfirmDialog.show(
      context,
      title: '确认清空',
      message: '确定要清空所有日志吗？此操作不可撤销。',
      confirmText: '清空',
      icon: Icons.delete_outline,
      confirmColor: context.appColors.error,
    );

    if (confirmed == true && mounted) {
      await ref.read(loggerServiceProvider).clearLogs();
      if (!mounted) return;
      _refreshDebounce?.cancel();
      _scheduleFilterApply();
      ToastUtils.showSuccess('日志已清空');
    }
  }

  /// 获取日志级别的颜色
  Color _getLevelColor(LogLevel level) =>
      LogLevelColors.levelColor(level, context.appColors);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: LibraryAppBar(
        title: '应用日志',
        actions: buildLogViewerAppBarActions(
          appColors: context.appColors,
          isExporting: _isExporting,
          onSearch: _showSearchDialog,
          onExportProblemReport: _exportProblemReport,
          onLevelChanged: _selectLevel,
          onCategoryChanged: _selectCategory,
          onExportLogs: _exportLogs,
          onCopyAllLogs: _copyAllLogs,
          onClearLogs: _clearLogs,
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? LogViewerErrorView(error: _loadError!, onRetry: _reloadLogs)
              : Column(
                  children: [
                    // 过滤状态提示
                    if (_hasActiveFilter)
                      LogViewerFilterBar(
                        selectedLevel: _selectedLevel,
                        selectedCategory: _selectedCategory,
                        searchQuery: _searchQuery,
                        resultCount: _displayedLogs.length,
                        onClearAll: _clearFilters,
                        onClearLevel: _clearLevel,
                        onClearCategory: _clearCategory,
                        onClearSearch: _clearSearch,
                      ),
                    // 日志列表（含空态引导）
                    Expanded(child: _buildLogList()),
                  ],
                ),
    );
  }

  /// 日志列表：按时间倒序（最新在最上方）。
  Widget _buildLogList() {
    if (_displayedLogs.isEmpty) {
      return LogViewerEmptyView(
        hasFilter: _hasActiveFilter,
        onClearFilters: _clearFilters,
        onRefresh: _reloadLogs,
      );
    }
    return LogViewerLogList(
      logs: _displayedLogs,
      onOpenLog: _showLogDetailDialog,
      onOpenStackTrace: _showStackTraceDialog,
    );
  }

  // ═══════════════════════════════════════════════════════════════
  // 对话框
  // ═══════════════════════════════════════════════════════════════

  /// 显示搜索对话框
  void _showSearchDialog() {
    final controller = TextEditingController(text: _searchQuery);
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('搜索日志'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '输入关键词搜索日志内容和标签...',
            border: OutlineInputBorder(),
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: _queueSearch,
          onSubmitted: (_) => _applySearch(controller.text),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _filterDebounce?.cancel();
              _selectedLevel = null;
              _selectedCategory = null;
              _searchQuery = '';
              _scheduleFilterApply();
            },
            child: const Text('清除'),
          ),
          FilledButton(
            onPressed: () => _applySearch(controller.text),
            child: const Text('搜索'),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  /// 应用搜索
  void _applySearch(String query) {
    _filterDebounce?.cancel();
    Navigator.pop(context);
    _searchQuery = query.trim();
    _scheduleFilterApply();
  }

  /// 显示堆栈信息对话框
  void _showStackTraceDialog(LogEntry log) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Icon(log.level.icon, color: _getLevelColor(log.level)),
            const SizedBox(width: 8),
            const Text('堆栈信息'),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Text(
              log.stackTrace ?? '无堆栈信息',
              style: Theme.of(context).textTheme.bodySmall!.copyWith(
                    fontFamily: 'monospace',
                  ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: log.stackTrace ?? ''));
              Navigator.pop(context);
              ToastUtils.showSuccess('已复制堆栈信息');
            },
            child: const Text('复制'),
          ),
        ],
      ),
    );
  }

  /// 单条日志的纯文本格式（用于复制全部信息）
  String _formatLogForCopy(LogEntry log) => LoggerService.formatLogForCopy(log);

  /// 复制单条日志全部信息到剪贴板
  Future<void> _copyLogEntry(LogEntry log) async {
    final text = _formatLogForCopy(log);
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ToastUtils.showSuccess('已复制日志全部信息到剪贴板');
    }
  }

  /// 显示日志详情对话框
  ///
  /// 展示单条日志的全部字段（时间/级别/分类/标签/消息/堆栈），
  /// 并提供"复制全部信息"按钮。展示内容与 [_formatLogForCopy] 一致，
  /// 确保"所见即所复制"。
  void _showLogDetailDialog(LogEntry log) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(log.level.icon, color: _getLevelColor(log.level)),
            const SizedBox(width: 8),
            const Text('日志详情'),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              _formatLogForCopy(log),
              style: Theme.of(ctx)
                  .textTheme
                  .bodySmall!
                  .copyWith(fontFamily: 'monospace'),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('复制全部信息'),
            onPressed: () async {
              await _copyLogEntry(log);
              if (ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ],
      ),
    );
  }
}
