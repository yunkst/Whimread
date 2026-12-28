/// HeadlessWebViewContentService 单元测试
///
/// 覆盖：
/// - _extractDomain URL 解析
/// - fetchContent 路由决策（Mock SiteScriptRepository）
/// - _recordFailure / _recordSuccess 健康度追踪
///
/// 不覆盖（需集成测试）：
/// - _ensureWebView / _loadPage / _executeContentScript 的 WebView 交互部分
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:novel_app/services/headless_webview_content_service.dart';
import 'package:novel_app/services/headless_webview_runtime.dart';
import 'package:novel_app/services/crawler/crawl_request_resolver.dart';
import 'package:novel_app/repositories/site_script_repository.dart';
import 'package:novel_app/models/site_script.dart';
import 'package:novel_app/services/logger_service.dart';
import 'package:novel_app/services/ocr_restore_service.dart';

import '../../helpers/test_database_setup.dart';

// ===== Mock SiteScriptRepository =====

class MockSiteScriptRepository extends Mock implements SiteScriptRepository {
  @override
  Future<SiteScript?> getByDomain(String domain) => super.noSuchMethod(
        Invocation.method(#getByDomain, [domain]),
        returnValue: Future<SiteScript?>.value(null),
        returnValueForMissingStub: Future<SiteScript?>.value(null),
      ) as Future<SiteScript?>;

  @override
  Future<SiteScript?> findByUrlHost(String host) => super.noSuchMethod(
        Invocation.method(#findByUrlHost, [host]),
        returnValue: Future<SiteScript?>.value(null),
        returnValueForMissingStub: Future<SiteScript?>.value(null),
      ) as Future<SiteScript?>;

  @override
  Future<void> setVerified(String id, bool verified) => super.noSuchMethod(
        Invocation.method(#setVerified, [id, verified]),
        returnValue: Future<void>.value(),
        returnValueForMissingStub: Future<void>.value(),
      ) as Future<void>;

  @override
  Future<void> markUsed(String id) => super.noSuchMethod(
        Invocation.method(#markUsed, [id]),
        returnValue: Future<void>.value(),
        returnValueForMissingStub: Future<void>.value(),
      ) as Future<void>;
}

// ===== Mock OcrRestoreService =====
//
// restorePuaInText 内部对单字符渲染/识别失败做了 per-codepoint try-catch
// （吞掉异常 + 替换 □），因此用 forTesting + 抛异常的 renderPua 无法触发
// restoreContentIfNeeded 的整体降级分支。改用 Mockito 直接 stub
// restorePuaInText 抛异常，才能验证降级路径。
class MockOcrRestoreService extends Mock implements OcrRestoreService {
  @override
  Future<OcrRestoreResult> restorePuaInText(String text, String? fontFamily) =>
      super.noSuchMethod(
        Invocation.method(#restorePuaInText, [text, fontFamily]),
        returnValue: Future<OcrRestoreResult>.value(
          OcrRestoreResult('', 0, 0),
        ),
        returnValueForMissingStub: Future<OcrRestoreResult>.value(
          OcrRestoreResult('', 0, 0),
        ),
      ) as Future<OcrRestoreResult>;
}

// ===== 测试辅助：构造 SiteScript =====

SiteScript _makeScript({
  String id = 'test-script-1',
  String domain = 'www.example.com',
  String chapterListJs = '',
  String chapterContentJs =
      '(async function(){ const PAGE_URL = \'{{URL}}\'; return JSON.stringify({title: "test", content: "test content"}); })()',
  int verified = 1,
}) {
  return SiteScript(
    id: id,
    domain: domain,
    urlPattern: '',
    chapterListJs: chapterListJs,
    chapterContentJs: chapterContentJs,
    sampleUrl: 'https://$domain/test',
    createdAt: DateTime.now().millisecondsSinceEpoch,
    lastUsedAt: DateTime.now().millisecondsSinceEpoch,
    useCount: 0,
    verified: verified,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  TestDatabaseSetup.init();

  late MockSiteScriptRepository mockScriptRepo;
  late HeadlessWebViewContentService service;

  setUp(() {
    LoggerService.resetForTesting();
    mockScriptRepo = MockSiteScriptRepository();
    // P1 后 fetchContent 走 resolver；旧版测试大多用 stub 的方法直接验证，
    // 这里构造一个带默认全局模式=desktop 的 resolver 即可。
    service = HeadlessWebViewContentService(
      scriptRepo: mockScriptRepo,
      resolver: CrawlRequestResolver(scriptRepo: mockScriptRepo),
    );
  });

  tearDown(() {
    service.dispose();
  });

  // ================================================================
  // _extractDomain — URL 解析
  // ================================================================
  group('_extractDomain', () {
    test('标准 HTTPS URL → 提取域名', () async {
      // 通过 fetchContent 间接验证：传入有效 URL + 无脚本 → 返回 null
      // 说明 Resolver 成功按 host 变体等价匹配脚本
      when(mockScriptRepo.findByUrlHost('www.example.com'))
          .thenAnswer((_) async => null);

      final result = await service.fetchContent(
        'https://www.example.com/chapter/1.html',
      );
      expect(result.isNoScript, isTrue);
      verify(mockScriptRepo.findByUrlHost('www.example.com')).called(1);
    });

    test('带端口号的 URL → 正确提取域名', () async {
      when(mockScriptRepo.findByUrlHost('www.example.com'))
          .thenAnswer((_) async => null);

      final result = await service.fetchContent(
        'https://www.example.com:8080/chapter/1.html',
      );
      expect(result.isNoScript, isTrue);
      verify(mockScriptRepo.findByUrlHost('www.example.com')).called(1);
    });

    test('带查询参数的 URL → 正确提取域名', () async {
      when(mockScriptRepo.findByUrlHost('www.example.com'))
          .thenAnswer((_) async => null);

      final result = await service.fetchContent(
        'https://www.example.com/chapter/1.html?page=2&ref=home',
      );
      expect(result.isNoScript, isTrue);
      verify(mockScriptRepo.findByUrlHost('www.example.com')).called(1);
    });

    test('子域名 URL → 完整提取子域名', () async {
      when(mockScriptRepo.findByUrlHost('m.alicesw.com'))
          .thenAnswer((_) async => null);

      final result = await service.fetchContent(
        'https://m.alicesw.com/chapter/1.html',
      );
      expect(result.isNoScript, isTrue);
      verify(mockScriptRepo.findByUrlHost('m.alicesw.com')).called(1);
    });

    test('非法 URL → 返回 noScript', () async {
      final result = await service.fetchContent('not-a-valid-url');
      expect(result.isNoScript, isTrue);
      // 非法 URL 不应调用 findByUrlHost
    });

    test('空字符串 → 返回 noScript', () async {
      final result = await service.fetchContent('');
      expect(result.isNoScript, isTrue);
      // 空字符串不应调用 findByUrlHost
    });
  });

  // ================================================================
  // fetchContent — 路由决策
  // ================================================================
  group('fetchContent 路由决策', () {
    test('域名无脚本 → 返回 noScript', () async {
      when(mockScriptRepo.findByUrlHost('www.noscript.com'))
          .thenAnswer((_) async => null);

      final result = await service.fetchContent(
        'https://www.noscript.com/chapter/1.html',
      );
      expect(result.isNoScript, isTrue);
    });

    test('有脚本但无 chapter_content_js → 返回 noScript', () async {
      final script = _makeScript(
        domain: 'www.example.com',
        chapterContentJs: '', // 空的内容脚本
      );
      when(mockScriptRepo.findByUrlHost('www.example.com'))
          .thenAnswer((_) async => script);

      final result = await service.fetchContent(
        'https://www.example.com/chapter/1.html',
      );
      expect(result.isNoScript, isTrue);
    });

    test('有脚本但 verified=0 → 仍尝试 WebView（与 verified=1 行为一致）', () async {
      // 修改记录（v1.7.21）：移除 !script.isVerified 闸门后，
      // verified=0 不再被跳过，会和 verified=1 一样走 WebView 提取。
      // 纯 Dart 测试环境没有平台实现，期望走到 _ensureWebView 后失败。
      // 这里跳过，行为由集成测试覆盖。
      expect(service, isNotNull);
    }, skip: '需要 flutter_inappwebview 平台实现（纯 Dart 测试环境不可用）');

    test('有脚本且 verified=1 → 尝试 WebView（因无原生运行时抛异常，返回 noScript）', () async {
      final script = _makeScript(domain: 'www.example.com');
      when(mockScriptRepo.findByUrlHost('www.example.com'))
          .thenAnswer((_) async => script);

      // 有 verified 脚本时会走到 _ensureWebView()，纯 Dart 测试中
      // HeadlessInAppWebView 无法初始化，会抛异常。
      // fetchContent 的 catch 块会捕获异常并返回 noScript。
      final result = await service.fetchContent(
        'https://www.example.com/chapter/1.html',
      );
      // 预期：WebView 初始化失败 → 异常被 catch → 返回 noScript
      // 同时会触发 _recordFailure
      expect(result.isNoScript, isTrue);
    }, skip: '需要 flutter_inappwebview 平台实现（纯 Dart 测试环境不可用）');

    // 已知覆盖缺口：优先级抢占（_shouldYield / _yieldedSignal）依赖真实
    // WebView 时序，纯 Dart 测试环境无法驱动。此处曾有一个只断言
    // `expect(service, isNotNull)` 的「假绿」测试（自述靠编译期保证），
    // 已改为显式 skip —— 让缺口在 CI 报告里可见，而不是被绿灯掩盖。
    // 待补：带 in-app-webview 平台桩的集成测试覆盖 high 抢占 low。
    test('高优先级可抢占进行中的低优先级抓取', () async {
      fail('需 in-app-webview 平台桩：抢占时序无法在纯 Dart 环境验证');
    }, skip: '已知覆盖缺口：需 in-app-webview 平台桩（抢占时序依赖真实 WebView）');
  });

  // ================================================================
  // _recordFailure / _recordSuccess — 健康度追踪
  // ================================================================
  group('脚本健康度追踪', () {
    test('连续失败 3 次 → 自动标记 verified=0', () async {
      final script = _makeScript(domain: 'www.example.com');
      when(mockScriptRepo.findByUrlHost('www.example.com'))
          .thenAnswer((_) async => script);

      // 3 次 fetchContent 都会因 WebView 不可用而失败
      // 每次失败都会调用 _recordFailure
      for (var i = 0; i < 3; i++) {
        await service.fetchContent(
          'https://www.example.com/chapter/$i.html',
        );
      }

      // 第 3 次失败后应调用 setVerified(scriptId, false)
      verify(mockScriptRepo.setVerified(script.id, false)).called(1);
    }, skip: '需要 flutter_inappwebview 平台实现（纯 Dart 测试环境不可用）');

    test('失败 2 次 → 不标记 unverified', () async {
      final script = _makeScript(domain: 'www.example.com');
      when(mockScriptRepo.findByUrlHost('www.example.com'))
          .thenAnswer((_) async => script);

      for (var i = 0; i < 2; i++) {
        await service.fetchContent(
          'https://www.example.com/chapter/$i.html',
        );
      }

      verifyNever(mockScriptRepo.setVerified(script.id, false));
    }, skip: '需要 flutter_inappwebview 平台实现（纯 Dart 测试环境不可用）');

    test('失败后成功 → 真实清除失败计数并标记已使用', () {
      final script =
          _makeScript(id: 'script-recovered', domain: 'www.example.com');
      final runtime = HeadlessWebViewRuntime(
        scriptRepo: mockScriptRepo,
        logPrefix: 'HeadlessWebViewTest',
      );
      addTearDown(runtime.dispose);

      runtime.recordFailure(script.id);
      runtime.recordFailure(script.id);
      runtime.recordSuccess(script.id);
      runtime.recordFailure(script.id);

      // 成功后计数从 0 重新开始：新增 1 次失败不应触发三连败阈值。
      verifyNever(mockScriptRepo.setVerified(script.id, false));
      verify(mockScriptRepo.markUsed(script.id)).called(1);

      runtime.recordFailure(script.id);
      runtime.recordFailure(script.id);
      verify(mockScriptRepo.setVerified(script.id, false)).called(1);
    });

    test('不同脚本的失败计数独立', () async {
      final script1 = _makeScript(id: 'script-1', domain: 'www.site1.com');
      final script2 = _makeScript(id: 'script-2', domain: 'www.site2.com');

      when(mockScriptRepo.findByUrlHost('www.site1.com'))
          .thenAnswer((_) async => script1);
      when(mockScriptRepo.findByUrlHost('www.site2.com'))
          .thenAnswer((_) async => script2);

      // script1 失败 2 次
      for (var i = 0; i < 2; i++) {
        await service.fetchContent('https://www.site1.com/chapter/$i.html');
      }

      // script2 失败 2 次
      for (var i = 0; i < 2; i++) {
        await service.fetchContent('https://www.site2.com/chapter/$i.html');
      }

      // 两个都没到 3 次，都不应标记 unverified
      verifyNever(mockScriptRepo.setVerified(script1.id, false));
      verifyNever(mockScriptRepo.setVerified(script2.id, false));

      // script1 再失败 1 次 → 到 3 次
      await service.fetchContent('https://www.site1.com/chapter/99.html');

      // 只有 script1 被标记
      verify(mockScriptRepo.setVerified(script1.id, false)).called(1);
      verifyNever(mockScriptRepo.setVerified(script2.id, false));
    }, skip: '需要 flutter_inappwebview 平台实现（纯 Dart 测试环境不可用）');
  });

  // ================================================================
  // dispose — 资源释放
  // ================================================================
  group('dispose', () {
    test('dispose 后服务正常清理', () {
      service.dispose();
      // 不抛异常即通过
      expect(service, isNotNull);
    });

    test('重复 dispose 不抛异常', () {
      service.dispose();
      service.dispose();
      expect(service, isNotNull);
    });
  });

  // ================================================================
  // restoreContentIfNeeded — OCR 还原编排（static @visibleForTesting）
  //
  // 抽成 static 函数便于在纯 Dart 环境单测 OCR 编排逻辑，
  // 绕开 WebView 平台实现限制（fetchContent 走到 _ensureWebView 会抛异常）。
  // ================================================================
  group('restoreContentIfNeeded (OCR 编排)', () {
    test('needsOcr=true 调 restoreService 还原 PUA', () async {
      final restore = OcrRestoreService.forTesting(
        renderPua: (cp, _) async => 'mock',
        recognizeImageFn: (_) async => '字',
      );
      final out = await HeadlessWebViewContentService.restoreContentIfNeeded(
        needsOcr: true,
        content: '前${String.fromCharCode(0xE3E8)}后',
        fontFamily: 'F',
        restoreService: restore,
      );
      expect(out, contains('字'));
      expect(out, isNot(contains(String.fromCharCode(0xE3E8))));
    });

    test('needsOcr=false 不还原直接返回原文', () async {
      final restore = OcrRestoreService.forTesting(
        renderPua: (_, __) async => '',
        recognizeImageFn: (_) async => 'X',
      );
      final out = await HeadlessWebViewContentService.restoreContentIfNeeded(
        needsOcr: false,
        content: '原文',
        fontFamily: null,
        restoreService: restore,
      );
      expect(out, '原文');
    });

    test('restoreService 抛异常降级返回原文', () async {
      // restorePuaInText 内部吞掉 per-codepoint 异常（替 □），
      // 故用 Mockito 直接 stub restorePuaInText 抛异常验证整体降级分支。
      final restore = MockOcrRestoreService();
      final original = '前${String.fromCharCode(0xE3E8)}后';
      when(restore.restorePuaInText(original, 'F'))
          .thenThrow(Exception('restore failed'));
      final out = await HeadlessWebViewContentService.restoreContentIfNeeded(
        needsOcr: true,
        content: original,
        fontFamily: 'F',
        restoreService: restore,
      );
      expect(out, original); // 降级
      verify(restore.restorePuaInText(original, 'F')).called(1);
    });

    test('fontFamily=null 降级返回原文不调 restoreService', () async {
      final restore = MockOcrRestoreService();
      final original = '前${String.fromCharCode(0xE3E8)}后';
      final out = await HeadlessWebViewContentService.restoreContentIfNeeded(
        needsOcr: true,
        content: original,
        fontFamily: null,
        restoreService: restore,
      );
      expect(out, original);
      verifyNever(restore.restorePuaInText(original, null));
    });

    test('fontFamily="" 降级返回原文不调 restoreService', () async {
      final restore = MockOcrRestoreService();
      final original = '前${String.fromCharCode(0xE3E8)}后';
      final out = await HeadlessWebViewContentService.restoreContentIfNeeded(
        needsOcr: true,
        content: original,
        fontFamily: '',
        restoreService: restore,
      );
      expect(out, original);
      verifyNever(restore.restorePuaInText(original, null));
    });
  });
}
