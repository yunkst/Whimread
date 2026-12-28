// SiteScriptCard 拆分后的轻量回归测试：锁定展示文案与子组件/弹窗契约。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/core/providers/webview_providers.dart';
import 'package:novel_app/controllers/site_script_verification_controller.dart';
import 'package:novel_app/models/site_script.dart';
import 'package:novel_app/repositories/site_script_repository.dart';
import 'package:novel_app/widgets/site_script/site_script_card.dart';
import 'package:novel_app/widgets/site_script/site_script_detail_dialog.dart';
import 'package:novel_app/widgets/site_script/site_script_verify_flow.dart';

SiteScript _script({bool enabled = true, int verified = 1}) => SiteScript(
      id: 'script-1',
      domain: 'demo.example',
      urlPattern: r'https://demo\.example/.*',
      chapterListJs: 'function list(){ return "{{URL}}"; }',
      chapterContentJs: 'function content(){ return "正文"; }',
      sampleUrl: 'https://demo.example/book/1',
      createdAt: DateTime(2026, 1, 2).millisecondsSinceEpoch,
      lastUsedAt: 0,
      useCount: 3,
      verified: verified,
      displayName: '演示站',
      enabled: enabled,
    );

class _FakeSiteScriptRepository implements SiteScriptRepository {
  @override
  Future<List<SiteScript>> getAll(
          {int limit = 50, ScriptSource? sourceFilter}) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FailingSiteScriptList extends SiteScriptListNotifier {
  _FailingSiteScriptList(super.ref);

  @override
  Future<void> setScriptEnabled(String id, bool enabled) async {
    throw StateError('enable failed');
  }

  @override
  Future<void> verifyScript(String id) async {
    throw StateError('verify failed');
  }
}

Widget _host(SiteScript script) => ProviderScope(
      child: MaterialApp(
        home: Scaffold(body: SiteScriptCard(script: script)),
      ),
    );

void main() {
  testWidgets('展示状态标签/使用统计，查看弹窗拆分后仍可打开两页签', (tester) async {
    final script = _script();
    await tester.pumpWidget(_host(script));

    expect(find.text('演示站'), findsOneWidget);
    expect(find.text('已验证'), findsOneWidget);
    expect(find.text('站点：demo.example'), findsOneWidget);
    expect(find.text('目录脚本'), findsOneWidget);
    expect(find.text('内容脚本'), findsOneWidget);
    expect(find.text('使用 3 次 · 2026-01-02'), findsOneWidget);
    for (final label in ['查看', '改名', '验证', '停用', '删除']) {
      expect(find.text(label), findsOneWidget);
    }

    await tester.tap(find.text('查看'));
    await tester.pumpAndSettle();
    expect(find.byType(SiteScriptDetailDialog), findsOneWidget);
    expect(find.widgetWithText(Tab, '目录脚本'), findsOneWidget);
    expect(find.widgetWithText(Tab, '内容脚本'), findsOneWidget);

    final listTexts = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((w) => w.data)
        .toList();
    expect(listTexts, contains(script.chapterListJs));

    await tester.tap(find.widgetWithText(Tab, '内容脚本'));
    await tester.pumpAndSettle();
    final contentTexts = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((w) => w.data)
        .toList();
    expect(contentTexts, contains(script.chapterContentJs));

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.byType(SiteScriptDetailDialog), findsNothing);
  });

  testWidgets('停用失败时提示错误且不显示成功提示', (tester) async {
    final script = _script();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          siteScriptRepositoryProvider
              .overrideWithValue(_FakeSiteScriptRepository()),
          siteScriptListProvider
              .overrideWith((ref) => _FailingSiteScriptList(ref)),
        ],
        child: MaterialApp(
          home: Scaffold(body: SiteScriptCard(script: script)),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('停用'));
    await tester.pump();

    expect(find.textContaining('enable failed'), findsOneWidget);
    expect(find.text('已停用脚本'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('验证结果持久化失败时不展示成功对话框', (tester) async {
    final script = _script();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          siteScriptRepositoryProvider
              .overrideWithValue(_FakeSiteScriptRepository()),
          siteScriptListProvider
              .overrideWith((ref) => _FailingSiteScriptList(ref)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showSiteScriptVerifyResultDialog(
                  context,
                  ref,
                  script,
                  'chapter_list_js',
                  script.sampleUrl,
                  const VerifyOutcome(resultStr: '[]', errorMsg: null),
                ),
                child: const Text('show result'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('show result'));
    await tester.pumpAndSettle();

    expect(find.textContaining('verify failed'), findsOneWidget);
    expect(find.text('执行成功'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('停用态展示已停用/启用，删除确认弹窗可打开取消', (tester) async {
    final script = _script(enabled: false, verified: 0);
    await tester.pumpWidget(_host(script));

    expect(find.text('已停用'), findsOneWidget);
    expect(find.text('启用'), findsOneWidget);
    expect(find.text('停用'), findsNothing);
    expect(find.text('已验证'), findsNothing);

    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除脚本'), findsOneWidget);
    expect(
      find.text('确定要删除 demo.example 的提取脚本吗？\n\n此操作不可撤销。'),
      findsOneWidget,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('删除脚本'), findsNothing);
  });
}
