import 'dart:async';
import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:novel_app/core/providers/extraction_task_providers.dart';
import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/services/novel_agent/agent_scenario.dart';
import 'package:novel_app/services/novel_agent/scenarios/webview_extract_scenario.dart';

import '../../webview_extract_prompt_test.mocks.dart';

const _url = 'https://example.com/novel/1/';
const _script = '''
(async function() {
  const PAGE_URL = '{{URL}}';
  return JSON.stringify({title: 'QA 小说', cover_url: '', font_family: 'serif', chapters: []});
})()
''';

Map<String, dynamic> _decode(String raw) =>
    jsonDecode(raw) as Map<String, dynamic>;

class _Fixture {
  _Fixture() {
    final provider = Provider<WebViewExtractScenario>((ref) {
      return WebViewExtractScenario(ref, controller, _url);
    });
    scenario = container.read(provider);
  }

  final controller = MockInAppWebViewController();
  final container = ProviderContainer();
  late final WebViewExtractScenario scenario;

  void stubValue(Object? value) {
    when(controller.callAsyncJavaScript(
      functionBody: anyNamed('functionBody'),
    )).thenAnswer((_) async => CallAsyncJavaScriptResult(value: value));
  }

  Future<Map<String, dynamic>> execute(Map<String, dynamic> args) async =>
      _decode(await scenario.executeTool('execute_js', args));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(LoggerService.resetForTesting);
  tearDown(LoggerService.resetForTesting);

  test('execute_js 成功平铺业务字段并登记可检查的 run_id', () async {
    final fixture = _Fixture();
    addTearDown(fixture.container.dispose);
    fixture.stubValue(jsonEncode({
      'title': 'QA 小说',
      'cover_url': '',
      'font_family': 'serif',
      'chapters': [],
    }));

    final result = await fixture.execute({'script': _script});
    final meta = result['__meta'] as Map<String, dynamic>;
    expect(result['title'], 'QA 小说');
    expect(meta['mode'], 'register');
    expect(meta['store_size'], 1);

    final inspected = _decode(await fixture.scenario
        .executeTool('inspect_script', {'run_id': meta['run_id']}));
    expect(inspected['script'], _script);
    expect(inspected['source'], 'execution');
    expect(inspected['test_url'], _url);
    expect(inspected['success'], isTrue);
  });

  test('run_id 重跑优先于 script 且不重复登记', () async {
    final fixture = _Fixture();
    addTearDown(fixture.container.dispose);
    fixture.stubValue(jsonEncode({'title': '第一次'}));
    final first = await fixture.execute({'script': _script});
    final runId = (first['__meta'] as Map<String, dynamic>)['run_id'];

    fixture.stubValue(jsonEncode({'title': '第二次'}));
    final replay = await fixture.execute({
      'run_id': runId,
      'script': _script.replaceFirst('QA 小说', '不应执行的脚本'),
    });

    expect(replay['title'], '第二次');
    expect((replay['__meta'] as Map<String, dynamic>)['mode'], 'replay');
    expect((replay['__meta'] as Map<String, dynamic>)['store_size'], 1);
    expect(
        (replay['__meta'] as Map<String, dynamic>)
            .containsKey('script_preview'),
        isFalse);
    final bodies = verify(fixture.controller.callAsyncJavaScript(
      functionBody: captureAnyNamed('functionBody'),
    )).captured;
    expect(bodies, hasLength(2));
    expect(bodies.every((body) => body.toString().contains('QA 小说')), isTrue);
  });

  test('缺少参数、未知 run_id 与非法脚本不调用 WebView', () async {
    final fixture = _Fixture();
    addTearDown(fixture.container.dispose);

    expect((await fixture.execute({}))['error'], 'missing_param');
    expect((await fixture.execute({'run_id': 'missing'}))['error'],
        'RUN_ID_NOT_FOUND');
    expect((await fixture.execute({'script': 'return 1;'}))['error'],
        'SCRIPT_VALIDATION_FAILED');

    verifyNever(fixture.controller.callAsyncJavaScript(
      functionBody: anyNamed('functionBody'),
    ));
    expect(
      fixture.container.read(extractionTaskNotifierProvider).state.currentTool,
      isNull,
    );
  });

  test('JS reject、超时与 null 结果映射为不同契约', () async {
    final fixture = _Fixture();
    addTearDown(fixture.container.dispose);

    when(fixture.controller.callAsyncJavaScript(
      functionBody: anyNamed('functionBody'),
    )).thenAnswer((_) async => CallAsyncJavaScriptResult(
          error: 'ReferenceError: missing is not defined',
        ));
    final rejected = await fixture.execute({'script': _script});
    expect(rejected['error'], 'JS_REFERENCE_ERROR');

    when(fixture.controller.callAsyncJavaScript(
      functionBody: anyNamed('functionBody'),
    )).thenThrow(TimeoutException('test timeout'));
    expect((await fixture.execute({'script': _script}))['error'], 'JS_TIMEOUT');

    when(fixture.controller.callAsyncJavaScript(
      functionBody: anyNamed('functionBody'),
    )).thenAnswer((_) async => null);
    final nullResult = await fixture.execute({'script': _script});
    expect(nullResult['result'], isNull);
    expect(nullResult.containsKey('__meta'), isFalse);
  });

  test('未知工具返回错误并清理当前工具状态', () async {
    final fixture = _Fixture();
    addTearDown(fixture.container.dispose);

    final result =
        _decode(await fixture.scenario.executeTool('not_a_tool', {}));

    expect(result['error'], 'unknown_tool');
    expect(
      fixture.container.read(extractionTaskNotifierProvider).state.currentTool,
      isNull,
    );
  });

  test('从未行动的空响应不注入保存提示', () async {
    final fixture = _Fixture();
    addTearDown(fixture.container.dispose);

    final injection = await fixture.scenario.onNoToolCalls([
      ChatMessage(role: 'assistant', content: '没有工具调用'),
    ]);

    expect(injection, isNull);
  });
}
