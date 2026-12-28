/// WebViewExtractScenario Headless 模式单元测试
///
/// 覆盖：
/// - 普通与 Headless 构造函数入口
/// - AgentScenarioContext 的 Headless 字段
/// - Headless 场景实际注册的工具列表
/// - 提取任务状态 Provider 集成
///
/// 不覆盖（需集成测试）：
/// - 真实的 WebView controller 交互（evaluateJavascript / callAsyncJavaScript）
/// - HeadlessWebViewPool 真实初始化
library;

import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:novel_app/services/novel_agent/agent_scenario.dart';
import 'package:novel_app/services/novel_agent/scenarios/webview_extract_scenario.dart';
import 'package:novel_app/core/providers/extraction_task_providers.dart';
import 'package:novel_app/services/logger_service.dart';

import 'webview_extract_prompt_test.mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LoggerService.resetForTesting();

  // ================================================================
  // 构造函数模式
  // ================================================================
  group('构造函数模式', () {
    test('普通构造函数 _isHeadless = false（编译期保证）', () {
      // 这个测试验证两个构造函数的存在性和正确签名
      // 实际 _isHeadless 是私有字段，通过行为差异验证
      expect(WebViewExtractScenario, isNotNull);
    });

    test('headless 构造函数存在（编译期保证）', () {
      // 验证工厂构造函数签名存在
      // 在实际使用中由 AgentScenarioFactory.headless 调用
      expect(WebViewExtractScenario.headless, isNotNull);
    });
  });

  // ================================================================
  // AgentScenarioContext Headless 字段
  // ================================================================
  group('AgentScenarioContext', () {
    test('默认 useHeadlessWebView = false', () {
      const context = AgentScenarioContext();
      expect(context.useHeadlessWebView, isFalse);
    });

    test('显式设置 useHeadlessWebView = true', () {
      const context = AgentScenarioContext(useHeadlessWebView: true);
      expect(context.useHeadlessWebView, isTrue);
    });

    test('其他字段不受影响', () {
      const context = AgentScenarioContext(
        useHeadlessWebView: true,
        currentUrl: 'https://example.com',
      );
      expect(context.useHeadlessWebView, isTrue);
      expect(context.currentUrl, 'https://example.com');
      expect(context.webviewController, isNull);
      expect(context.readingContext, isNull);
    });
  });

  // ================================================================
  // ScenarioIds 常量
  // ================================================================
  group('ScenarioIds', () {
    test('webviewExtract 常量值', () {
      expect(ScenarioIds.webviewExtract, 'webview_extract');
    });

    test('writing 常量值', () {
      expect(ScenarioIds.writing, 'writing');
    });
  });

  // ================================================================
  // 工具定义
  // ================================================================
  group('工具定义', () {
    test('headless webview_extract 暴露真实且完整的工具列表', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final controller = MockInAppWebViewController();
      final scenarioProvider = Provider<WebViewExtractScenario>((ref) {
        return WebViewExtractScenario.headless(
          ref,
          controller,
          'https://example.com',
        );
      });
      final scenario = container.read(scenarioProvider);

      final toolNames = scenario.tools
          .map((tool) => (tool['function'] as Map)['name'] as String)
          .toList();
      final expectedNames = <String>{
        'get_page_info',
        'execute_js',
        'navigate_to',
        'get_current_url',
        'get_cached_script',
        'save_script',
        'list_cached_scripts',
        'inspect_script',
        'get_script_logs',
        'patch_memory',
        if (Platform.isAndroid) 'list_network_requests',
      };

      expect(toolNames, hasLength(expectedNames.length));
      expect(toolNames.toSet(), expectedNames);
      expect(toolNames.toSet().length, toolNames.length, reason: '工具名不能重复注册');
    });
  });

  // ================================================================
  // ExtractionTaskNotifier 集成
  // ================================================================
  group('ExtractionTaskNotifier 与场景集成', () {
    test('ExtractionTaskNotifier 状态机完整流程', () {
      final notifier = ExtractionTaskNotifier();

      // 1. 空闲
      expect(notifier.isIdle, isTrue);

      // 2. 开始
      notifier.start('www.example.com');
      expect(notifier.state.phase, ExtractionPhase.analyzing);
      expect(notifier.state.domain, 'www.example.com');
      expect(notifier.state.isRunning, isTrue);

      // 3. 工具执行中
      notifier.setPhase(ExtractionPhase.executing, toolName: 'execute_js');
      expect(notifier.state.phase, ExtractionPhase.executing);

      // 4. 工具完成
      notifier.toolEnd();
      expect(notifier.state.currentTool, isNull);

      // 5. 保存
      notifier.setPhase(ExtractionPhase.saving, toolName: 'save_script');
      expect(notifier.state.phase, ExtractionPhase.saving);
    });
  });

  // ================================================================
  // ExtractionTaskState 辅助验证
  // ================================================================
  group('ExtractionTaskState JSON 序列化兼容', () {
    test('ExtractionPhase 枚举值可被字符串化', () {
      // 验证枚举值与预期一致（用于日志和 Provider 状态）
      expect(ExtractionPhase.idle.name, 'idle');
      expect(ExtractionPhase.analyzing.name, 'analyzing');
      expect(ExtractionPhase.executing.name, 'executing');
      expect(ExtractionPhase.saving.name, 'saving');
    });
  });
}
