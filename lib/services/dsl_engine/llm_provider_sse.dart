/// LLM Provider — SSE 解析器
///
/// 从原 `llm_provider.dart` 上帝文件拆分。本文件承载 SSE 流式协议解析：
/// [StreamingResult] 结果模型、[SseParser] 解析骨架、
/// 以及流式 tool_call delta 聚合辅助 [_ToolCallDelta]。
library;

import 'dart:convert';

import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/services/dsl_engine/llm_provider_config.dart';

// -- SSE 解析器 --

/// 流式响应累积结果（Phase 1: 支持 tool_calls 收集）
///
/// 注意：默认构造函数创建的是**可变**空列表，便于在流式消费中
/// 逐 chunk add/addAll。
class StreamingResult {
  final List<String> contentChunks;
  final List<String> reasoningChunks;
  final List<Map<String, dynamic>> toolCallDeltas;
  final Map<String, dynamic>? usage;
  final String? finishReason;

  /// 创建可变空列表实例（用于流式累积）
  StreamingResult({
    List<String>? contentChunks,
    List<String>? reasoningChunks,
    List<Map<String, dynamic>>? toolCallDeltas,
    this.usage,
    this.finishReason,
  })  : contentChunks = contentChunks ?? [],
        reasoningChunks = reasoningChunks ?? [],
        toolCallDeltas = toolCallDeltas ?? [];

  String get fullContent => contentChunks.join();

  /// 从累积的 tool_call deltas 构建最终的 ToolCall 列表
  List<ToolCall> buildToolCalls() {
    return _aggregateDeltas()
        .values
        .where((d) => d.name != null && d.name!.isNotEmpty)
        .map((d) {
      var args = <String, dynamic>{};
      final argsStr = d.argumentsBuffer.toString();
      if (argsStr.isNotEmpty) {
        try {
          final decoded = jsonDecode(argsStr);
          if (decoded is Map<String, dynamic>) {
            args = decoded;
          } else {
            args = markParseError(
              detail: 'JSON 解析成功但不是对象: ${decoded.runtimeType}',
              raw: argsStr,
            );
          }
        } catch (e) {
          LoggerService.instance.w(
            'Streaming tool_call arguments 解析失败: '
            'name=${d.name}, id=${d.id}, argsLen=${argsStr.length}, err=$e',
            category: LogCategory.ai,
            tags: ['dsl', 'llm', 'tool_call', 'streaming_parse_error'],
          );
          args = markParseError(detail: e.toString(), raw: argsStr);
        }
      }
      // id 兜底合成：OpenAI 协议要求 tool 消息的 tool_call_id 与 assistant
      // tool_calls[].id 精确配对，空串 id 会被严格校验的上游直接拒 400，
      // 宽松上游在多工具调用/多轮历史下归属歧义（反馈 id=2「工具错乱」根因）。
      // 按流内 index 合成稳定占位；配对语义由「紧跟其前的 assistant 消息」
      // 保证，跨轮重名不影响匹配。
      final callId =
          (d.id != null && d.id!.isNotEmpty) ? d.id! : 'call_${d.index}';
      return ToolCall(id: callId, name: d.name ?? '', arguments: args);
    }).toList();
  }

  /// 按 delta['index'] 聚合 tool_call deltas（[buildToolCalls] 共用的
  /// 聚合骨架，含 id/name 空串防御）
  Map<int, _ToolCallDelta> _aggregateDeltas() {
    if (toolCallDeltas.isEmpty) return {};
    final aggregated = <int, _ToolCallDelta>{};
    for (final delta in toolCallDeltas) {
      final idx = (delta['index'] as int?) ?? 0;
      final entry =
          aggregated.putIfAbsent(idx, () => _ToolCallDelta(index: idx));

      final id = delta['id'] as String?;
      // 空串视为缺失：部分网关(DeepSeek 经 new-api)在后续 delta 帧把 id 发成
      // ""，一旦 if(id != null) 放过会覆盖首帧已聚合的真 id。与下方 name 的
      // 空串防御同型。
      if (id != null && id.isNotEmpty) entry.id = id;

      final func = delta['function'] as Map<String, dynamic>?;
      if (func != null) {
        // 空串视为缺失：OpenAI 规范在后续 delta 帧省略 name 字段，
        // 但 DeepSeek-V4-Pro 通过 new-api 网关时会把 name 发成 ""（实测见
        // tmp/sse_capture_<ts>.txt frame #56）。一旦 if(name != null)
        // 放过，会覆盖首帧已聚合的真名（如"list_prompt_tags"），下游将
        // 用空函数名调用未知工具。空串不写入即可兼容两种格式。
        final name = func['name'] as String?;
        if (name != null && name.isNotEmpty) entry.name = name;
        final args = func['arguments'] as String?;
        if (args != null) entry.argumentsBuffer.write(args);
      }
    }
    return aggregated;
  }
}

class _ToolCallDelta {
  final int index;
  String? id;
  String? name;
  final StringBuffer argumentsBuffer = StringBuffer();

  _ToolCallDelta({required this.index});
}

class SseParser {
  /// 单遍解析 SSE data 帧，同时提取 content、reasoning、tool_calls、usage
  /// 与 finish_reason，避免同一响应被重复 split/jsonDecode。
  static (
    List<String>,
    List<String>,
    List<Map<String, dynamic>>,
    Map<String, dynamic>?,
    String?
  ) _parseDataPayload(String raw) {
    final content = <String>[];
    final reasoning = <String>[];
    final toolCallDeltas = <Map<String, dynamic>>[];
    Map<String, dynamic>? usage;
    String? finishReason;

    for (final line in raw.split('\n')) {
      if (!line.startsWith('data:')) continue;
      final payload = line.substring(5).trim();
      if (payload.isEmpty || payload == '[DONE]') continue;
      try {
        final json = jsonDecode(payload) as Map<String, dynamic>;
        final rawUsage = json['usage'];
        if (rawUsage is Map<String, dynamic>) usage = rawUsage;
        final choices = json['choices'] as List?;
        if (choices == null || choices.isEmpty) continue;
        final first = choices.first as Map<String, dynamic>;
        final rawFinish = first['finish_reason'];
        if (rawFinish is String) finishReason = rawFinish;
        final delta = first['delta'] as Map<String, dynamic>?;
        if (delta == null) continue;

        final rc = delta['reasoning_content'];
        if (rc is String && rc.isNotEmpty) reasoning.add(rc);
        final c = delta['content'];
        if (c is String && c.isNotEmpty) content.add(c);
        final tcDeltas = delta['tool_calls'] as List?;
        if (tcDeltas != null) {
          for (final tc in tcDeltas) {
            if (tc is Map<String, dynamic>) toolCallDeltas.add(tc);
          }
        }
      } catch (_) {
        LoggerService.instance.w(
          'SSE 行解析失败: $line',
          category: LogCategory.ai,
          tags: ['dsl', 'llm', 'sse'],
        );
      }
    }
    return (content, reasoning, toolCallDeltas, usage, finishReason);
  }

  /// 解析流式响应为 StreamingResult（content/reasoning/tool_calls/usage）。
  static StreamingResult parseStreamingResult(String raw) {
    final (content, reasoning, toolCalls, usage, finishReason) =
        _parseDataPayload(raw);
    return StreamingResult(
      contentChunks: content,
      reasoningChunks: reasoning,
      toolCallDeltas: toolCalls,
      usage: usage,
      finishReason: finishReason,
    );
  }
}
