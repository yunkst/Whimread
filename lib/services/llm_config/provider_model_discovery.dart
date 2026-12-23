/// 供应商模型列表发现 + 连接测试
///
/// 调 `GET {baseUrl}/models`（OpenAI 兼容），带 `Authorization: Bearer <key>`：
/// - 200 → 解析 `data[].id` 列表（去重、排序）；
/// - 401/403 → key 无效；
/// - 其它 / 网络失败 → 不支持列表查询或不可达，调用方退回「手动输入模型 ID」。
///
/// 测试连接与拉取模型列表是同一个请求，只是 UI 用途不同。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../models/llm_provider_config.dart';

/// 单次模型列表查询结果
class ModelDiscoveryResult {
  final List<String> models;
  final int? statusCode;

  /// 面向用户的中文失败文案；成功为 null。
  final String? errorMessage;

  const ModelDiscoveryResult({
    required this.models,
    this.statusCode,
    this.errorMessage,
  });

  bool get ok => errorMessage == null;

  static ModelDiscoveryResult failure(String message,
      {int? statusCode}) =>
      ModelDiscoveryResult(
        models: const [],
        statusCode: statusCode,
        errorMessage: message,
      );
}

/// HTTP 传输抽象（便于单测注入）
abstract class ModelDiscoveryHttp {
  /// 返回 (状态码, 响应体)。网络异常应抛出。
  Future<({int statusCode, String body})> getJson(
    String url,
    Map<String, String> headers,
  );
}

class IOModelDiscoveryHttp implements ModelDiscoveryHttp {
  static const Duration _timeout = Duration(seconds: 15);

  @override
  Future<({int statusCode, String body})> getJson(
    String url,
    Map<String, String> headers,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse(url);
      final request = await client.getUrl(uri);
      headers.forEach(request.headers.set);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(_timeout);
      final body = await response.transform(utf8.decoder).join().timeout(_timeout);
      return (statusCode: response.statusCode, body: body);
    } finally {
      client.close(force: true);
    }
  }
}

class ProviderModelDiscovery {
  ProviderModelDiscovery({ModelDiscoveryHttp? http})
      : _http = http ?? IOModelDiscoveryHttp();

  final ModelDiscoveryHttp _http;

  /// 构造 models 端点 URL：`{baseUrl}/models`（baseUrl 已规范化）。
  static String modelsUrl(String baseUrl) {
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return '$base/models';
  }

  /// 拉取模型列表。
  ///
  /// 永不抛出：所有失败都映射成 [ModelDiscoveryResult.errorMessage]。
  Future<ModelDiscoveryResult> fetchModels({
    required String baseUrl,
    required String apiKey,
  }) async {
    final base = baseUrl.trim();
    if (base.isEmpty) {
      return ModelDiscoveryResult.failure('请先填写 API 地址');
    }
    if (!LlmProviderConfig.isAllowedBaseUrl(base)) {
      return ModelDiscoveryResult.failure(
        'API 地址需以 https:// 开头（本机地址可用 http://localhost / 127.0.0.1）',
      );
    }
    if (apiKey.trim().isEmpty) {
      return ModelDiscoveryResult.failure('请先填写 API Key');
    }
    final url = modelsUrl(base);
    try {
      final resp = await _http.getJson(url, {
        'Authorization': 'Bearer ${apiKey.trim()}',
      });
      final code = resp.statusCode;
      if (code >= 200 && code < 300) {
        final models = parseModelsResponse(resp.body);
        if (models == null) {
          return ModelDiscoveryResult.failure(
            '返回内容不是有效的模型列表（该供应商可能不支持查询模型）',
            statusCode: code,
          );
        }
        return ModelDiscoveryResult(models: models, statusCode: code);
      }
      if (code == 401 || code == 403) {
        return ModelDiscoveryResult.failure(
          'API Key 无效或已过期（HTTP $code）',
          statusCode: code,
        );
      }
      if (code == 404) {
        return ModelDiscoveryResult.failure(
          '该供应商不支持查询模型列表（HTTP 404），请手动输入模型 ID',
          statusCode: code,
        );
      }
      return ModelDiscoveryResult.failure(
        '连接失败（HTTP $code），请检查地址与 Key',
        statusCode: code,
      );
    } on TimeoutException {
      return ModelDiscoveryResult.failure('连接超时，请检查网络或 API 地址');
    } on SocketException catch (e) {
      return ModelDiscoveryResult.failure('无法连接服务器：${e.message}');
    } on HandshakeException {
      return ModelDiscoveryResult.failure('TLS 握手失败，请检查 API 地址');
    } on FormatException {
      return ModelDiscoveryResult.failure('API 地址格式不正确');
    } catch (e) {
      return ModelDiscoveryResult.failure('连接失败：$e');
    }
  }

  /// 解析 `{data:[{id:...}]}`；也兼容 `{models:[{name:...}]}` 形态。
  /// 无法解析返回 null。
  static List<String>? parseModelsResponse(String body) {
    dynamic json;
    try {
      json = jsonDecode(body);
    } catch (_) {
      return null;
    }
    if (json is! Map) return null;
    final rawList = json['data'] ?? json['models'];
    if (rawList is! List) return null;
    final ids = <String>{};
    for (final item in rawList) {
      if (item is String && item.trim().isNotEmpty) {
        ids.add(item.trim());
      } else if (item is Map) {
        final id = item['id'] ?? item['name'] ?? item['model'];
        if (id is String && id.trim().isNotEmpty) ids.add(id.trim());
      }
    }
    final sorted = ids.toList()..sort();
    return sorted;
  }
}
