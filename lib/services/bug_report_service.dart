/// 一键导出问题报告（bug 自动化闭环的取证入口）
///
/// 把 通用日志 + 最近 LLM 调用记录 + 版本/平台信息 打包成单个文本文件，
/// 写到 App **外部存储专属目录**（Android:
/// `/storage/emulated/0/Android/data/com.example.novel_app/files/`）——
/// 该目录 USB 调试下 adb 可直接 `pull`（无需 root / debuggable 构建），
/// 是「手机一键导出 → 电脑 adb 自动拉取」修复闭环的落点；
/// 拿不到外部存储时回退应用文档目录。
///
/// 报告只包含用户本机的日志与请求内容，不包含 API Key
/// （LLM 调用记录的请求头不落盘，记录体本身无鉴权字段）。
library;

import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'llm_logger/llm_call_record.dart';
import 'llm_logger/llm_logger.dart';
import 'logger_service.dart';

class BugReportService {
  BugReportService._();

  /// 导出问题报告文件，返回文件路径；失败抛出由调用方提示。
  static Future<File> exportProblemReport({
    int llmRecentLimit = 20,
    DateTime Function()? clock,
  }) async {
    final now = clock?.call() ?? DateTime.now();
    final packageInfo = await PackageInfo.fromPlatform();
    final logs = LoggerService.instance.getLogs();
    final llmRecords =
        await LlmLogger.instance.getRecent(limit: llmRecentLimit);

    final content = buildReportContent(
      version: '${packageInfo.version}+${packageInfo.buildNumber}',
      platform: _platformLabel(),
      generatedAt: now,
      logs: logs,
      llmRecords: llmRecords,
    );

    final directory = await _targetDirectory();
    final ts = now.millisecondsSinceEpoch;
    final file = File('${directory.path}/bug_report_$ts.txt');
    await file.writeAsString(content, flush: true);
    return file;
  }

  /// 报告落盘目录：优先外部存储专属目录（adb 可拉），失败回退文档目录。
  static Future<Directory> _targetDirectory() async {
    try {
      final external = await getExternalStorageDirectory();
      if (external != null) return external;
    } catch (_) {
      // 非 Android / 外部存储不可用 → 回退
    }
    return getApplicationDocumentsDirectory();
  }

  static String _platformLabel() {
    final os = Platform.operatingSystem;
    final version = Platform.operatingSystemVersion;
    return '$os ($version)';
  }

  /// 纯函数组装报告内容（便于单测）。
  ///
  /// [includeLlmBodies] 默认 false：LLM 请求/响应体可能含用户小说正文与
  /// AI 生成内容，报告会被引导分享给开发者，默认只保留元信息摘要。
  static String buildReportContent({
    required String version,
    required String platform,
    required DateTime generatedAt,
    required List<LogEntry> logs,
    required List<LlmCallRecord> llmRecords,
    bool includeLlmBodies = false,
  }) {
    final buffer = StringBuffer();
    buffer.writeln('=== Whimread 问题报告 ===');
    buffer.writeln('生成时间: $generatedAt');
    buffer.writeln('版本: $version');
    buffer.writeln('平台: $platform');
    buffer.writeln('日志条数: ${logs.length}');
    buffer.writeln('LLM 记录条数: ${llmRecords.length}');

    buffer.writeln();
    buffer.writeln('==== 应用日志（新在后） ====');
    for (final log in logs) {
      final stack = log.stackTrace != null ? '\n${log.stackTrace}' : '';
      final tags = log.tags.isEmpty ? '' : ' [${log.tags.join(',')}]';
      buffer.writeln(
        '[${log.timestamp.toIso8601String()}] [${log.level.label}]'
        '$tags ${log.message}$stack',
      );
    }
    if (logs.isEmpty) buffer.writeln('（无）');

    buffer.writeln();
    buffer.writeln('==== 最近 LLM 调用（新在后，最多 ${llmRecords.length} 条） ====');
    for (final r in llmRecords) {
      buffer.writeln(
        '--- ${r.timestamp.toIso8601String()} ${r.endpoint} '
        'model=${r.model} ${r.isSuccess ? "OK" : "FAIL"}'
        '${r.durationMs != null ? " ${r.durationMs}ms" : ""}'
        '${r.errorMessage != null ? " error=${r.errorMessage}" : ""} ---',
      );
      if (includeLlmBodies) {
        buffer.writeln('request: ${r.requestBody}');
        if (r.responseBody != null) buffer.writeln('response: ${r.responseBody}');
      } else {
        buffer.writeln(
          'request: <已省略 ${r.requestBody.length} 字符，含用户内容>',
        );
        if (r.responseBody != null) {
          buffer.writeln(
            'response: <已省略 ${r.responseBody!.length} 字符，含生成内容>',
          );
        }
      }
    }
    if (llmRecords.isEmpty) buffer.writeln('（无）');

    return buffer.toString();
  }
}
