/// ProviderModelDiscovery 单测
///
/// 不触网：注入假 [ModelDiscoveryHttp] 模拟各状态码与响应体。
/// 验证 GET {baseUrl}/models 的 URL 规范化、鉴权头、响应解析与中文错误文案。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/services/llm_config/provider_model_discovery.dart';

class _FakeHttp implements ModelDiscoveryHttp {
  _FakeHttp(this.handler);

  final Future<({int statusCode, String body})> Function(
      String url, Map<String, String> headers) handler;

  String? lastUrl;
  Map<String, String>? lastHeaders;

  @override
  Future<({int statusCode, String body})> getJson(
      String url, Map<String, String> headers) {
    lastUrl = url;
    lastHeaders = headers;
    return handler(url, headers);
  }
}

void main() {
  test('modelsUrl 去除尾斜杠拼 /models', () {
    expect(ProviderModelDiscovery.modelsUrl('https://api.x.com/v1'),
        'https://api.x.com/v1/models');
    expect(ProviderModelDiscovery.modelsUrl('https://api.x.com/v1/'),
        'https://api.x.com/v1/models');
  });

  group('parseModelsResponse', () {
    test('解析 OpenAI data[].id 并去重排序', () {
      final models = ProviderModelDiscovery.parseModelsResponse(
        '{"data":[{"id":"b"},{"id":"a"},{"id":"b"}]}',
      );
      expect(models, ['a', 'b']);
    });

    test('兼容 models[].name 形态', () {
      final models = ProviderModelDiscovery.parseModelsResponse(
        '{"models":[{"name":"m2"},{"name":"m1"}]}',
      );
      expect(models, ['m1', 'm2']);
    });

    test('兼容 data 为字符串数组', () {
      expect(ProviderModelDiscovery.parseModelsResponse('{"data":["x","y"]}'),
          ['x', 'y']);
    });

    test('非法 JSON / 非对象 / 无列表 → null', () {
      expect(ProviderModelDiscovery.parseModelsResponse('not json'), isNull);
      expect(ProviderModelDiscovery.parseModelsResponse('[]'), isNull);
      expect(ProviderModelDiscovery.parseModelsResponse('{"data":{}}'), isNull);
    });

    test('空白 id 被忽略', () {
      expect(
        ProviderModelDiscovery.parseModelsResponse('{"data":[{"id":"  "},{"id":"x"}]}'),
        ['x'],
      );
    });
  });

  group('fetchModels', () {
    test('200 → 返回解析出的模型列表 + Bearer 鉴权头', () async {
      final http = _FakeHttp((url, headers) async => (
            statusCode: 200,
            body: '{"data":[{"id":"deepseek-chat"},{"id":"deepseek-reasoner"}]}',
          ));
      final discovery = ProviderModelDiscovery(http: http);

      final r = await discovery.fetchModels(
        baseUrl: 'https://api.deepseek.com/v1',
        apiKey: 'sk-key',
      );

      expect(r.ok, isTrue);
      expect(r.models, ['deepseek-chat', 'deepseek-reasoner']);
      expect(http.lastUrl, 'https://api.deepseek.com/v1/models');
      expect(http.lastHeaders?['Authorization'], 'Bearer sk-key');
    });

    test('401 → API Key 无效文案', () async {
      final discovery = ProviderModelDiscovery(
        http: _FakeHttp((_, __) async => (statusCode: 401, body: '')),
      );
      final r = await discovery.fetchModels(
          baseUrl: 'https://x.com/v1', apiKey: 'sk');
      expect(r.ok, isFalse);
      expect(r.statusCode, 401);
      expect(r.errorMessage, contains('API Key 无效'));
    });

    test('404 → 提示不支持查询模型列表 / 手动输入', () async {
      final discovery = ProviderModelDiscovery(
        http: _FakeHttp((_, __) async => (statusCode: 404, body: '')),
      );
      final r = await discovery.fetchModels(
          baseUrl: 'https://x.com/v1', apiKey: 'sk');
      expect(r.errorMessage, contains('不支持查询模型列表'));
      expect(r.errorMessage, contains('手动输入'));
    });

    test('500 → 通用连接失败文案带状态码', () async {
      final discovery = ProviderModelDiscovery(
        http: _FakeHttp((_, __) async => (statusCode: 500, body: '')),
      );
      final r = await discovery.fetchModels(
          baseUrl: 'https://x.com/v1', apiKey: 'sk');
      expect(r.errorMessage, contains('500'));
    });

    test('200 但响应体不可解析 → 返回无效列表文案', () async {
      final discovery = ProviderModelDiscovery(
        http: _FakeHttp((_, __) async => (statusCode: 200, body: '<html>')),
      );
      final r = await discovery.fetchModels(
          baseUrl: 'https://x.com/v1', apiKey: 'sk');
      expect(r.ok, isFalse);
      expect(r.errorMessage, contains('不是有效的模型列表'));
    });

    test('空 baseUrl / 空 apiKey → 立即失败，不发请求', () async {
      final discovery = ProviderModelDiscovery(
        http: _FakeHttp((_, __) async => fail('不应发请求')),
      );
      expect(
        (await discovery.fetchModels(baseUrl: ' ', apiKey: 'sk')).errorMessage,
        contains('API 地址'),
      );
      expect(
        (await discovery.fetchModels(baseUrl: 'https://x.com/v1', apiKey: ' '))
            .errorMessage,
        contains('API Key'),
      );
    });

    test('超时 → 连接超时文案', () async {
      final discovery = ProviderModelDiscovery(
        http: _FakeHttp(
            (_, __) => Future.error(TimeoutException('t'))),
      );
      final r = await discovery.fetchModels(
          baseUrl: 'https://x.com/v1', apiKey: 'sk');
      expect(r.errorMessage, contains('超时'));
    });

    test('SocketException → 无法连接服务器', () async {
      final discovery = ProviderModelDiscovery(
        http: _FakeHttp(
            (_, __) => Future.error(const SocketException('refused'))),
      );
      final r = await discovery.fetchModels(
          baseUrl: 'https://x.com/v1', apiKey: 'sk');
      expect(r.errorMessage, contains('无法连接服务器'));
    });

    test('HandshakeException → TLS 握手失败', () async {
      final discovery = ProviderModelDiscovery(
        http: _FakeHttp(
            (_, __) => Future.error(const HandshakeException('bad cert'))),
      );
      final r = await discovery.fetchModels(
          baseUrl: 'https://x.com/v1', apiKey: 'sk');
      expect(r.errorMessage, contains('TLS'));
    });
  });
}
