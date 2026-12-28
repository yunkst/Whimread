// ignore_for_file: lines_longer_than_80_chars
//
// 架构守卫测试：把 docs/architecture.md 的硬规则变成 CI 可执行的检查。
// allowlist 只允许缩小：若某条目已不再违规（文件已拆分/合规或已删除），
// 测试会失败并提示移除条目，防止债务清单僵尸化。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../helpers/architecture_scanner.dart';

void main() {
  final libDir = Directory('lib');
  late List<File> dartFiles;

  setUpAll(() {
    expect(libDir.existsSync(), isTrue, reason: '请在项目根目录运行测试');
    dartFiles = ArchitectureScanner.collectDartFiles(libDir);
  });

  String rel(File f) => ArchitectureScanner.normalizePath(f.path);

  bool inDir(File f, String dir) => rel(f).startsWith('$dir/');

  List<String> importsOf(File f) {
    final out = <String>[];
    for (final line in f.readAsLinesSync()) {
      final t = line.trim();
      if (!t.startsWith('import ') && !t.startsWith('export ')) continue;
      out.add(t);
    }
    return out;
  }

  group('R1 UI 不直接访问数据库/仓储实现', () {
    test(
        'screens/widgets 禁止 import sqflite、database_connection 与 repositories 实现',
        () {
      const allow = <String>{};
      final violations = <String>[];
      for (final f in dartFiles) {
        if (!inDir(f, 'lib/screens') && !inDir(f, 'lib/widgets')) continue;
        for (final imp in importsOf(f)) {
          final forbidden = imp.contains('package:sqflite/') ||
              imp.contains('database_connection.dart') ||
              (imp.contains('/repositories/') &&
                  !imp.contains('/core/interfaces/'));
          if (forbidden) {
            violations.add('${rel(f)}: $imp');
          }
        }
      }
      final unexpected = violations
          .where((v) => !allow.any((path) => v.startsWith('$path: ')))
          .toList();
      expect(unexpected, isEmpty,
          reason: 'UI 层禁止直接依赖数据库/仓储实现，请通过 controller 或 query provider 访问');
      expect(allow.every((p) => violations.any((v) => v.startsWith('$p: '))),
          isTrue,
          reason:
              'allowlist 中存在已不再违规的条目，请删除：${allow.where((p) => !violations.any((v) => v.startsWith('$p: '))).toList()}');
    });

    test('screens/widgets 禁止直接 read/watch/listen RepositoryProvider', () {
      // 存量债精确到“文件 + provider”，迁移后必须同步删除，避免整文件永久豁免。
      const allow = <String>{
        'lib/screens/agent_memory_management_screen.dart: agentMemoryRepositoryProvider',
        'lib/screens/background_setting_screen.dart: novelRepositoryProvider',
        'lib/screens/book_page_screen.dart: novelRepositoryProvider',
        'lib/screens/bookshelf_screen.dart: novelRepositoryProvider',
        'lib/screens/character_detail_screen.dart: characterRepositoryProvider',
        'lib/screens/character_edit_screen.dart: characterRepositoryProvider',
        'lib/screens/character_revision_history_screen.dart: characterRepositoryProvider',
        'lib/screens/llm_provider_edit_screen.dart: llmConfigRepositoryProvider',
        'lib/screens/outline_screen.dart: outlineRepositoryProvider',
        'lib/screens/reader_screen.dart: novelRepositoryProvider',
        'lib/screens/reader_screen.dart: chapterRepositoryProvider',
        'lib/screens/reader_screen.dart: chapterVersionRepositoryProvider',
        'lib/screens/reader_screen.dart: readerMarkRepositoryProvider',
        'lib/screens/reader_screen.dart: readerBookmarkRepositoryProvider',
        'lib/screens/relationship_graph_screen.dart: chapterRepositoryProvider',
        'lib/screens/text_game/text_game_play_controller.dart: textGameRepositoryProvider',
        'lib/screens/text_game/text_game_play_controller.dart: novelRepositoryProvider',
        'lib/screens/text_game/text_game_play_controller.dart: characterRepositoryProvider',
        'lib/screens/text_game/text_game_settings_edit_screen.dart: textGameRepositoryProvider',
        'lib/screens/text_game/text_game_settings_edit_screen.dart: novelRepositoryProvider',
        'lib/screens/text_game/text_game_settings_edit_screen.dart: characterRepositoryProvider',
        'lib/screens/webview_browser_screen.dart: siteScriptRepositoryProvider',
        'lib/widgets/agent_chat/agent_novel_picker_dialog.dart: novelRepositoryProvider',
        'lib/widgets/agent_chat/chapter_rewrite_entry_card.dart: novelRepositoryProvider',
        'lib/widgets/agent_chat/chapter_rewrite_entry_card.dart: chapterRepositoryProvider',
        'lib/widgets/agent_chat/chat_history_list_item.dart: chatSessionRepositoryProvider',
        'lib/widgets/agent_chat/companion_panel.dart: novelRepositoryProvider',
        'lib/widgets/agent_chat/side_story_entry_card.dart: novelRepositoryProvider',
        'lib/widgets/book_page/book_page_actions.dart: novelRepositoryProvider',
        'lib/widgets/book_page/book_page_actions.dart: chapterRepositoryProvider',
        'lib/widgets/character/character_gallery_section.dart: characterRepositoryProvider',
        'lib/widgets/reader/version_history_sheet.dart: chapterVersionRepositoryProvider',
        'lib/widgets/site_bookshelf_refresh_sheet.dart: siteScriptRepositoryProvider',
        'lib/widgets/site_bookshelf_refresh_sheet.dart: novelRepositoryProvider',
        'lib/widgets/site_bookshelf_refresh_sheet.dart: bookshelfRepositoryProvider',
        'lib/widgets/text_game/game_delete_confirm.dart: textGameRepositoryProvider',
        'lib/widgets/text_game/game_settings_sheet.dart: novelRepositoryProvider',
        'lib/widgets/text_game/game_settings_sheet.dart: characterRepositoryProvider',
        'lib/widgets/webview_add_novel_button.dart: novelRepositoryProvider',
        'lib/widgets/webview_add_novel_button.dart: siteScriptRepositoryProvider',
        'lib/widgets/webview_import_bookshelf_button.dart: siteScriptRepositoryProvider',
        'lib/widgets/webview_import_bookshelf_button.dart: novelRepositoryProvider',
      };
      final violations = <String>{};
      for (final f in dartFiles) {
        if (!inDir(f, 'lib/screens') && !inDir(f, 'lib/widgets')) continue;
        for (final provider in ArchitectureScanner.repositoryProviderAccesses(
            f.readAsStringSync())) {
          violations.add('${rel(f)}: $provider');
        }
      }
      final unexpected = violations.difference(allow).toList();
      expect(unexpected, isEmpty,
          reason:
              'UI 层禁止直接访问 RepositoryProvider，请迁移到 query/command provider：$unexpected');
      final stale = allow.difference(violations).toList();
      expect(stale, isEmpty, reason: 'R1 allowlist 已失效，请删除：$stale');
    });
  });

  group('R2 services/controllers 不反向依赖 UI 层', () {
    test('禁止 import material / widgets / screens 与 WidgetRef', () {
      const allow = <String>{
        // Reader 滚动拼接几何依赖 Flutter 控制器与分段模型，待后续下沉
        'lib/controllers/reader_concat_controller.dart',
        // 分页排版纯测量依赖 ParagraphMetrics（位于 models，保留历史兼容）
        'lib/services/reader_pagination/reader_paginator.dart',
        // 崩溃上报/启动器需要弹窗入口，待改为 UI 侧回调
        'lib/services/native_crash_reporter.dart',
        'lib/services/agent_launcher/contextual_agent_launcher.dart',
        // 日志服务使用 Color 做终端/日志着色
        'lib/services/logger_service.dart',
        // 自动滚动控制器使用 WidgetsBinding 调度帧回调
        'lib/services/auto_scroll_controller.dart',
      };
      final violations = <String>{};
      for (final f in dartFiles) {
        if (!inDir(f, 'lib/services') && !inDir(f, 'lib/controllers')) {
          continue;
        }
        for (final imp in importsOf(f)) {
          final forbidden = imp.contains('package:flutter/material.dart') ||
              imp.contains('package:flutter/widgets.dart') ||
              imp.contains('/widgets/') ||
              imp.contains('/screens/');
          if (forbidden) violations.add('${rel(f)}: $imp');
        }
        if (ArchitectureScanner.hasWidgetRef(f.readAsStringSync())) {
          violations.add('${rel(f)}: WidgetRef');
        }
      }
      final unexpected = violations
          .where((v) => !allow.any((path) => v.startsWith('$path: ')))
          .toList();
      expect(unexpected, isEmpty,
          reason:
              'service/controller 不得依赖 UI 层；需要 UI 反馈时返回结果交由 presentation 处理：$unexpected');
      expect(allow.every((p) => violations.any((v) => v.startsWith('$p: '))),
          isTrue,
          reason:
              'allowlist 中存在已不再违规的条目，请删除：${allow.where((p) => !violations.any((v) => v.startsWith('$p: '))).toList()}');
    });
  });

  group('R3 状态管理约定', () {
    test('冻结新增 StateNotifierProvider / StateProvider / ChangeNotifierProvider',
        () {
      const allow = <String>{
        'lib/core/providers/agent_scenario_provider.dart',
        'lib/core/providers/chat_session_providers.dart',
        'lib/core/providers/current_novel_provider.dart',
        'lib/core/providers/extraction_task_providers.dart',
        'lib/core/providers/llm_providers_provider.dart',
        'lib/core/providers/prompt_tag_management_notifier.dart',
        'lib/core/providers/reading_context_providers.dart',
        'lib/core/providers/scenario_sessions_provider.dart',
        'lib/core/providers/text_game_providers.dart',
        'lib/core/providers/webview_providers.dart',
        'lib/screens/text_game/text_game_play_controller.dart',
      };
      final re = RegExp(
        r'\b(StateNotifierProvider|StateProvider|ChangeNotifierProvider)\s*(?:<|\(|\.autoDispose|\.family)',
      );
      final violations = <String>{};
      for (final f in dartFiles) {
        for (final line in f.readAsLinesSync()) {
          final t = line.trim();
          if (t.startsWith('//')) continue;
          if (re.hasMatch(t)) {
            violations.add(rel(f));
            break;
          }
        }
      }
      final unexpected = violations.difference(allow).toList();
      expect(unexpected, isEmpty,
          reason:
              '新代码请使用 @riverpod Notifier/AsyncNotifier；禁止新增遗留 Provider 类型：$unexpected');
      final stale = allow.difference(violations).toList();
      expect(stale, isEmpty, reason: 'R3 allowlist 已失效，请删除：$stale');
    });

    test('禁止在 screens/widgets 下定义 Provider', () {
      const allow = <String>{
        'lib/screens/settings_screen.dart',
        'lib/screens/text_game/text_game_play_controller.dart',
      };
      final re = RegExp(r'^(?:final|const)\s+\w*Provider\s*=|^@[Rr]iverpod\b');
      final violations = <String>{};
      for (final f in dartFiles) {
        if (!inDir(f, 'lib/screens') && !inDir(f, 'lib/widgets')) continue;
        for (final line in f.readAsLinesSync()) {
          if (re.hasMatch(line.trim())) {
            violations.add(rel(f));
            break;
          }
        }
      }
      final unexpected = violations.difference(allow).toList();
      expect(unexpected, isEmpty,
          reason:
              'Provider 应定义在 lib/core/providers/（或模块 providers 目录），不得写在 screens/widgets：$unexpected');
      final stale = allow.difference(violations).toList();
      expect(stale, isEmpty, reason: 'R3 allowlist 已失效，请删除：$stale');
    });

    test('禁止新增全局可变 Notifier / 单例', () {
      // 存量债：日志、偏好、媒体与重试信号仍是进程级单例；Reader/伴随面板的
      // 顶层 ValueNotifier 待下沉为实例状态。只允许缩小，不允许新增。
      const allow = <String>{
        'lib/screens/reader_screen.dart',
        'lib/services/dsl_engine/retry_signals.dart',
        'lib/services/logger_service.dart',
        'lib/services/media/cover_cache_service.dart',
        'lib/services/media/media_store.dart',
        'lib/widgets/agent_chat/companion_panel.dart',
      };
      final violations = <String>{};
      for (final f in dartFiles) {
        if (ArchitectureScanner.globalMutableStateDeclarations(
                f.readAsStringSync())
            .isNotEmpty) {
          violations.add(rel(f));
        }
      }
      final unexpected = violations.difference(allow).toList();
      expect(unexpected, isEmpty,
          reason: '共享可变状态请使用 Riverpod 或实例作用域，禁止新增全局 Notifier/单例：$unexpected');
      final stale = allow.difference(violations).toList();
      expect(stale, isEmpty, reason: 'R3 全局状态 allowlist 已失效，请删除：$stale');
    });
  });

  group('R4 文件规模预算', () {
    test(
        '按逻辑库累计行数：screen/controller/provider ≤600；service/widget/repository/main ≤800',
        () {
      // part 文件按 library 归属累计，避免通过拆 part 绕过预算。
      const allow = <String>{
        'lib/screens/reader_screen.dart',
        'lib/controllers/reader_concat_controller.dart',
        'lib/core/providers/scenario_session.dart',
        'lib/core/providers/webview_providers.dart',
        'lib/repositories/chapter_repository.dart',
        'lib/services/novel_agent/scenarios/text_game_scenario.dart',
        'lib/services/novel_agent/scenarios/webview_extract_webview_ops.dart',
        'lib/widgets/reader/reader_page_view.dart',
        'lib/widgets/reader/reader_settings_sheet.dart',
      };
      final violations = <String>{};
      final groups = ArchitectureScanner.logicalLibraries(dartFiles);
      for (final entry in groups.entries) {
        final path = entry.key;
        final int budget;
        if (path.startsWith('lib/screens/') ||
            path.startsWith('lib/controllers/') ||
            path.startsWith('lib/core/providers/')) {
          budget = 600;
        } else if (path.startsWith('lib/services/') ||
            path.startsWith('lib/widgets/') ||
            path.startsWith('lib/repositories/') ||
            path == 'lib/main.dart') {
          budget = 800;
        } else {
          continue;
        }
        final lines = entry.value.fold<int>(
          0,
          (sum, file) => sum + file.readAsLinesSync().length,
        );
        if (lines > budget) violations.add(path);
      }
      final unexpected = violations.difference(allow).toList();
      expect(unexpected, isEmpty, reason: '以下逻辑库超出规模预算，请拆分：$unexpected');
      final stale = allow.difference(violations).toList();
      expect(stale, isEmpty, reason: 'R4 allowlist 已达标/已删除，请移除：$stale');
    });
  });

  group('R6 SQL 只出现在数据层', () {
    test('禁止数据层外直接使用 DatabaseExecutor 或 SQL 形态 CRUD', () {
      final violations = <String>{};
      for (final f in dartFiles) {
        final path = rel(f);
        if (path.startsWith('lib/repositories/') ||
            path.startsWith('lib/core/database/') ||
            path.startsWith('lib/core/interfaces/') ||
            path.startsWith('lib/services/backup/') ||
            path == 'lib/services/backup_service.dart') {
          continue;
        }
        final hits =
            ArchitectureScanner.sqlBoundaryViolations(f.readAsStringSync());
        if (hits.isNotEmpty) violations.add('$path: ${hits.join(' | ')}');
      }
      expect(violations, isEmpty,
          reason:
              'SQL 必须收敛在 repositories / database / backup 内，违规：$violations');
    });
  });
}
