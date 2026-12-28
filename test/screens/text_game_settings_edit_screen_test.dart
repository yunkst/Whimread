import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/interfaces/repositories/i_character_repository.dart';
import 'package:novel_app/core/interfaces/repositories/i_novel_repository.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/models/character.dart';
import 'package:novel_app/models/novel.dart';
import 'package:novel_app/models/text_game.dart';
import 'package:novel_app/repositories/text_game_repository.dart';
import 'package:novel_app/screens/text_game/text_game_settings_edit_screen.dart';

class _FakeTextGameRepository implements TextGameRepository {
  TextGame? game;
  Object? loadError;
  Object? saveError;
  int loadCalls = 0;
  int saveCalls = 0;
  Completer<TextGame?>? loadCompleter;
  Completer<int>? saveCompleter;

  @override
  Future<TextGame?> getById(int id) {
    loadCalls++;
    if (loadCompleter != null) return loadCompleter!.future;
    if (loadError != null) return Future.error(loadError!);
    return Future.value(game);
  }

  @override
  Future<int> update(TextGame game) {
    saveCalls++;
    if (saveCompleter != null) return saveCompleter!.future;
    if (saveError != null) return Future.error(saveError!);
    this.game = game;
    return Future.value(1);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeNovelRepository implements INovelRepository {
  @override
  Future<Novel?> getNovelById(int id) async => Novel(
        id: id,
        title: '来源小说',
        author: '作者',
        url: 'https://example.com/novel/1',
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCharacterRepository implements ICharacterRepository {
  @override
  Future<List<Character>> getCharacters(String novelUrl) async => [
        Character(id: 1, novelUrl: novelUrl, name: '玩家角色'),
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

TextGame _game() => TextGame(
      id: 1,
      title: '初始标题',
      sourceNovelId: 1,
      sourceNovelTitle: '来源小说',
      settings: const GameSettings(
        coreExperience: '快速成长',
        worldview: '架空世界',
        opening: '故事开始',
        characterIds: [1],
        playerCharacterId: 1,
      ),
      chatSessionId: 10,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

Future<void> _pump(
  WidgetTester tester,
  _FakeTextGameRepository repo,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        textGameRepositoryProvider.overrideWithValue(repo),
        novelRepositoryProvider.overrideWithValue(_FakeNovelRepository()),
        characterRepositoryProvider
            .overrideWithValue(_FakeCharacterRepository()),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const TextGameSettingsEditScreen(gameId: 1),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('加载失败展示错误与重试，重试成功后保留可编辑表单', (tester) async {
    final repo = _FakeTextGameRepository()
      ..loadError = StateError('load failed');
    await _pump(tester, repo);
    await tester.pump();

    expect(find.textContaining('load failed'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    repo.loadError = null;
    repo.game = _game();
    await tester.tap(find.text('重试'));
    await tester.pump();

    expect(find.text('编辑设定'), findsOneWidget);
    expect(find.text('保存设定'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(7));
  });

  testWidgets('保存失败提示错误、保留表单并恢复保存按钮', (tester) async {
    final repo = _FakeTextGameRepository()
      ..game = _game()
      ..saveError = StateError('save failed');
    await _pump(tester, repo);
    await tester.pump();

    await tester.enterText(find.byType(TextField).first, '用户修改后的标题');
    await tester.tap(find.text('保存设定'));
    await tester.pumpAndSettle();

    expect(find.textContaining('save failed'), findsOneWidget);
    expect(find.text('编辑设定'), findsOneWidget);
    expect(find.text('用户修改后的标题'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byWidgetPredicate((widget) => widget is FilledButton),
          )
          .onPressed,
      isNotNull,
    );
    expect(repo.saveCalls, 1);
  });

  testWidgets('保存成功后才提示并关闭页面', (tester) async {
    final repo = _FakeTextGameRepository()..game = _game();
    repo.saveCompleter = Completer<int>();
    await _pump(tester, repo);
    await tester.pump();

    await tester.tap(find.text('保存设定'));
    await tester.pump();
    expect(find.text('编辑设定'), findsOneWidget);
    expect(find.textContaining('设定已保存'), findsNothing);

    repo.saveCompleter!.complete(1);
    await tester.pumpAndSettle();
    expect(find.text('编辑设定'), findsNothing);
  });
}
