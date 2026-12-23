/// BugReportService.buildReportContent 纯函数单测
///
/// 问题报告是「手机一键导出 → 电脑 adb 拉取」修复闭环的取证载体，
/// 锁定内容契约：头部元信息 / 应用日志（含级别与标签）/ LLM 调用
/// 摘要与请求体 / 空段占位。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/services/bug_report_service.dart';
import 'package:novel_app/services/llm_logger/llm_call_record.dart';
import 'package:novel_app/services/logger_service.dart';

LogEntry _log(
  String message, {
  LogLevel level = LogLevel.info,
  List<String> tags = const [],
  String? stackTrace,
}) {
  return LogEntry(
    timestamp: DateTime(2026, 12, 20, 12, 30, 45),
    level: level,
    message: message,
    category: LogCategory.ai,
    tags: tags,
    stackTrace: stackTrace,
  );
}

void main() {
  test('报告头部包含版本 / 平台 / 生成时间', () {
    final content = BugReportService.buildReportContent(
      version: '3.3.0-preview.3+173',
      platform: 'android (Android 15)',
      generatedAt: DateTime(2026, 12, 20, 18, 0),
      logs: const [],
      llmRecords: const [],
    );
    expect(content, contains('版本: 3.3.0-preview.3+173'));
    expect(content, contains('平台: android (Android 15)'));
    expect(content, contains('生成时间: 2026-12-20 18:00'));
  });

  test('应用日志段：级别 / 标签 / 堆栈都进入报告', () {
    final content = BugReportService.buildReportContent(
      version: '1.0.0+1',
      platform: 'android',
      generatedAt: DateTime(2026, 12, 20),
      logs: [
        _log('保存章节失败',
            level: LogLevel.error,
            tags: ['chapter', 'save'],
            stackTrace: '#0 main (file.dart:1)'),
        _log('普通信息'),
      ],
      llmRecords: const [],
    );
    expect(content, contains('==== 应用日志'));
    expect(content, contains('[ERROR] [chapter,save] 保存章节失败'));
    expect(content, contains('#0 main (file.dart:1)'));
    expect(content, contains('普通信息'));
  });

  test('LLM 调用段：摘要行 + 请求体 / 响应体', () {
    final record = LlmCallRecord(
      id: 'llm_123',
      timestamp: DateTime(2026, 12, 20, 12, 0),
      endpoint: 'https://api.deepseek.com/v1/chat/completions',
      model: 'deepseek-chat',
      isStreaming: true,
      requestBody: '{"model":"deepseek-chat"}',
      responseBody: '{"choices":[]}',
      durationMs: 1500,
      isSuccess: false,
      errorMessage: 'HTTP 401',
    );
    final content = BugReportService.buildReportContent(
      version: '1.0.0+1',
      platform: 'android',
      generatedAt: DateTime(2026, 12, 20),
      logs: const [],
      llmRecords: [record],
    );
    expect(content, contains('==== 最近 LLM 调用'));
    expect(content, contains('https://api.deepseek.com/v1/chat/completions'));
    expect(content, contains('model=deepseek-chat'));
    expect(content, contains('FAIL'));
    expect(content, contains('error=HTTP 401'));
    // 默认不导出请求/响应正文（含用户小说/AI 生成内容）
    expect(content, isNot(contains('request: {"model":"deepseek-chat"}')));
    expect(content, isNot(contains('response: {"choices":[]}')));
    expect(content, contains('request: <已省略'));
    expect(content, contains('response: <已省略'));

    // 显式调试开关开启时才包含正文
    final withBodies = BugReportService.buildReportContent(
      version: '1.0.0+1',
      platform: 'android',
      generatedAt: DateTime(2026, 12, 20),
      logs: const [],
      llmRecords: [record],
      includeLlmBodies: true,
    );
    expect(withBodies, contains('request: {"model":"deepseek-chat"}'));
    expect(withBodies, contains('response: {"choices":[]}'));
  });

  test('空日志 / 空 LLM 记录 → 占位（无）', () {
    final content = BugReportService.buildReportContent(
      version: '1.0.0+1',
      platform: 'android',
      generatedAt: DateTime(2026, 12, 20),
      logs: const [],
      llmRecords: const [],
    );
    expect(content, contains('（无）'));
    expect('==== 应用日志'.allMatches(content), hasLength(1));
    expect('==== 最近 LLM 调用'.allMatches(content), hasLength(1));
  });
}
