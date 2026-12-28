import 'dart:async';
import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:novel_app/core/providers/extraction_task_providers.dart';
import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/services/novel_agent/agent_scenario.dart';
import 'package:novel_app/services/novel_agent/scenarios/webview_extract_page_context.dart';
import 'package:novel_app/services/novel_agent/scenarios/webview_extract_page_scripts.dart';
import 'package:novel_app/services/novel_agent/scenarios/webview_extract_scenario.dart';
import 'package:novel_app/services/novel_agent/scenarios/webview_extract_webview_ops.dart';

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

  test('navigate_to 提交重定向后的实际 URL，后续 execute_js 使用实时 URL', () async {
    final fixture = _Fixture();
    addTearDown(fixture.container.dispose);
    var urlReads = 0;
    when(fixture.controller.getUrl()).thenAnswer((_) async {
      urlReads++;
      return WebUri(urlReads == 1
          ? _url
          : 'https://example.com/final/chapter?token=secret');
    });
    when(fixture.controller.loadUrl(urlRequest: anyNamed('urlRequest')))
        .thenAnswer((_) async {});
    fixture.stubValue(jsonEncode({'title': '实时 URL'}));

    final navigated =
        _decode(await fixture.scenario.executeTool('navigate_to', {
      'url': 'https://example.com/redirect',
    }));
    expect(navigated['url'], 'https://example.com/final/chapter?token=secret');
    expect(navigated['generation'], 1);

    await fixture.execute({'script': _script});
    final body = verify(fixture.controller.callAsyncJavaScript(
      functionBody: captureAnyNamed('functionBody'),
    )).captured.single as String;
    expect(
        body,
        contains(
            'const PAGE_URL = ${jsonEncode('https://example.com/final/chapter?token=secret')};'));
    expect(body, isNot(contains("''https://")));
  });

  test('save_script 试运行提交重定向实际 URL 并推进 generation', () async {
    final fixture = _Fixture();
    addTearDown(fixture.container.dispose);
    const requested = 'https://example.com/test';
    const actual = 'https://example.com/final?token=secret';
    when(fixture.controller.getUrl()).thenAnswer((_) async => WebUri(actual));
    when(fixture.controller.loadUrl(urlRequest: anyNamed('urlRequest')))
        .thenAnswer((_) async {});
    fixture.stubValue(jsonEncode({'title': 'saved'}));
    final pageContext = WebViewExtractPageContext(_url);
    final ops = WebViewExtractWebViewOps(
      controller: fixture.controller,
      currentUrl: _url,
      isHeadless: true,
      pageContext: pageContext,
    );

    final run = await ops.runScriptOnTestUrl(_script, requested);
    expect(run.error, isNull);
    expect(pageContext.url, actual);
    expect(pageContext.generation, 1);
    final body = verify(fixture.controller.callAsyncJavaScript(
      functionBody: captureAnyNamed('functionBody'),
    )).captured.single as String;
    expect(body, contains('const PAGE_URL = ${jsonEncode(actual)};'));
  });

  test('get_page_info 使用实时 URL 而不是构造快照', () async {
    final fixture = _Fixture();
    addTearDown(fixture.container.dispose);
    when(fixture.controller.getUrl())
        .thenAnswer((_) async => WebUri('https://example.com/live'));
    when(fixture.controller.evaluateJavascript(source: anyNamed('source')))
        .thenAnswer((invocation) async {
      return invocation.namedArguments[#source] ==
              WebViewExtractPageScripts.domSimplifyJs
          ? '<main>live</main>'
          : jsonEncode({'pageType': 'chapter', 'title': 'live'});
    });

    final info =
        _decode(await fixture.scenario.executeTool('get_page_info', {}));
    expect(info['url'], 'https://example.com/live');
  });

  test('get_script_logs 只返回当前站点及子域且带 domain 标签的日志', () async {
    final fixture = _Fixture();
    addTearDown(fixture.container.dispose);
    final logger = LoggerService.instance;
    logger.i('旧日志', category: LogCategory.crawler, tags: ['headless-webview']);
    logger
        .i('主站日志', category: LogCategory.crawler, tags: ['domain:example.com']);
    logger.i('子域日志',
        category: LogCategory.crawler, tags: ['domain:sub.example.com']);
    logger
        .i('外站日志', category: LogCategory.crawler, tags: ['domain:other.test']);
    logger.i('伪装子域',
        category: LogCategory.crawler, tags: ['domain:example.com.evil.test']);

    final logs =
        _decode(await fixture.scenario.executeTool('get_script_logs', {}));
    final messages = (logs['logs'] as List)
        .map((log) => (log as Map<String, dynamic>)['message'])
        .toList();
    expect(messages, containsAll(['主站日志', '子域日志']));
    expect(messages, isNot(contains('旧日志')));
    expect(messages, isNot(contains('外站日志')));
    expect(messages, isNot(contains('伪装子域')));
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

  test('list_network_requests 经分发器读取场景 recorder，dispose 后清空', () async {
    final fixture = _Fixture();
    addTearDown(fixture.container.dispose);

    fixture.scenario.networkRecorder.add(
      url: 'https://example.com/api/chapters?token=secret',
      method: 'GET',
      headers: const {'cookie': 'sid=1', 'x-trace': 'ok'},
    );

    final listed = _decode(
      await fixture.scenario.executeTool('list_network_requests', {}),
    );
    expect(listed['total'], 1);
    final requests = (listed['requests'] as List).cast<Map<String, dynamic>>();
    expect(requests.single['url'], contains('/api/chapters'));
    expect(requests.single['request_headers']['cookie'], '<redacted>');
    expect(requests.single['request_headers']['x-trace'], 'ok');

    fixture.scenario.disposeNetworkRecorder();
    final afterDispose = _decode(
      await fixture.scenario.executeTool('list_network_requests', {}),
    );
    expect(afterDispose['total'], 0);
  });

  test('cleanup 执行工厂注入的清理任务且只执行一次', () async {
    final fixture = _Fixture();
    addTearDown(fixture.container.dispose);
    var cleaned = 0;

    fixture.scenario.setCleanupTask(() async {
      cleaned += 1;
      fixture.scenario.disposeNetworkRecorder();
    });

    await fixture.scenario.cleanup();
    await fixture.scenario.cleanup();

    expect(cleaned, 1);
  });
}
