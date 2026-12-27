/// 书架完整级联删除的事务性回归测试。
///
/// 覆盖：绑定查询 fail-closed、成功清理游戏/会话/番外树、任一步写入失败时
/// 整笔回滚（包括已先行删除的游戏与番外），以及失败后重试可成功。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/database/database_connection.dart';
import 'package:novel_app/core/providers/bookshelf_mutation_provider.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/models/chat_session.dart';
import 'package:novel_app/models/novel.dart';
import 'package:novel_app/models/text_game.dart';
import 'package:novel_app/repositories/chat_session_repository.dart';
import 'package:novel_app/repositories/novel_repository.dart';
import 'package:novel_app/repositories/side_story_repository.dart';
import 'package:novel_app/repositories/text_game_repository.dart';
import 'package:novel_app/services/novel_agent/agent_scenario.dart'
    show ScenarioIds;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../helpers/test_database_setup.dart' as test_db;

const _mainUrl = 'https://example.com/main';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;
  late DatabaseConnection connection;
  late NovelRepository novelRepo;
  late TextGameRepository gameRepo;
  late ChatSessionRepository chatRepo;
  late SideStoryRepository sideStoryRepo;
  late ProviderContainer container;

  setUp(() async {
    db = await test_db.TestDatabaseSetup.createInMemoryDatabase();
    connection = DatabaseConnection.forTesting(db);
    novelRepo = NovelRepository(dbConnection: connection);
    gameRepo = TextGameRepository(dbConnection: connection);
    chatRepo = ChatSessionRepository(dbConnection: connection);
    sideStoryRepo = SideStoryRepository(dbConnection: connection);
    container = ProviderContainer(
      overrides: [
        databaseConnectionProvider.overrideWithValue(connection),
        novelRepositoryProvider.overrideWithValue(novelRepo),
        textGameRepositoryProvider.overrideWithValue(gameRepo),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<Novel> seedMain() async {
    await novelRepo.addToBookshelf(
      Novel(title: '主线', author: '作者', url: _mainUrl),
    );
    await db.insert('novel_chapters', {
      'novelUrl': _mainUrl,
      'chapterUrl': '$_mainUrl#ch1',
      'title': '第一章',
      'chapterIndex': 0,
    });
    await db.insert('chapter_cache', {
      'novelUrl': _mainUrl,
      'chapterUrl': '$_mainUrl#ch1',
      'title': '第一章',
      'content': '正文',
      'chapterIndex': 0,
      'cachedAt': 1,
    });
    return (await novelRepo.getNovelByUrl(_mainUrl))!;
  }

  Future<({int sessionId, int gameId})> seedGame(Novel novel) async {
    final sessionId = await chatRepo.createSession(
      ChatSession(scenarioId: ScenarioIds.textGame, title: '剧情'),
    );
    await db.insert('chat_messages', {
      'sessionId': sessionId,
      'role': 'user',
      'content': '开始',
      'timestamp': 1,
      'agentMsgIndex': 0,
    });
    final now = DateTime(2026);
    final gameId = await gameRepo.create(
      TextGame(
        title: '绑定游戏',
        sourceNovelId: novel.id,
        sourceNovelTitle: novel.title,
        settings: const GameSettings(),
        chatSessionId: sessionId,
        createdAt: now,
        updatedAt: now,
      ),
    );
    return (sessionId: sessionId, gameId: gameId);
  }

  Future<List<String>> seedSideStoryTree() async {
    final parent = await sideStoryRepo.createSideStory(
      title: '番外',
      anchorNovelUrl: _mainUrl,
      anchorChapterUrl: '$_mainUrl#ch1',
    );
    final child = await sideStoryRepo.createSideStory(
      title: '子番外',
      anchorNovelUrl: parent.url,
      anchorChapterUrl: '${parent.url}#ch1',
    );
    for (final url in [parent.url, child.url]) {
      await db.insert('novel_chapters', {
        'novelUrl': url,
        'chapterUrl': '$url#ch1',
        'title': '番外章',
        'chapterIndex': 0,
      });
      await db.insert('chapter_cache', {
        'novelUrl': url,
        'chapterUrl': '$url#ch1',
        'title': '番外章',
        'content': '番外正文',
        'chapterIndex': 0,
        'cachedAt': 1,
      });
    }
    return [parent.url, child.url];
  }

  Future<int> count(String table, {String? where, List<Object?>? args}) async {
    final rows = await db.query(
      table,
      where: where,
      whereArgs: args,
      columns: ['COUNT(*) AS n'],
    );
    return rows.single['n'] as int;
  }

  test('成功：原子清理绑定游戏、剧情会话与多层番外，保留主线章节缓存', () async {
    final main = await seedMain();
    final game = await seedGame(main);
    final sideUrls = await seedSideStoryTree();

    final otherId = await novelRepo.addToBookshelf(
      Novel(title: '另一本', author: '作者', url: 'https://example.com/other'),
    );
    final other = (await novelRepo.getNovelByUrl('https://example.com/other'))!;
    expect(other.id, otherId);
    final otherGame = await seedGame(other);

    final notifier = container.read(bookshelfMutationProvider.notifier);
    expect(await notifier.boundGames(main), hasLength(1));

    await notifier.removeNovelCascade(main);

    expect(await count('bookshelf', where: 'url = ?', args: [_mainUrl]), 0);
    expect(await count('text_games', where: 'id = ?', args: [game.gameId]), 0);
    expect(
      await count('chat_sessions', where: 'id = ?', args: [game.sessionId]),
      0,
    );
    expect(
      await count('chat_messages',
          where: 'sessionId = ?', args: [game.sessionId]),
      0,
    );
    expect(
      await count('text_games', where: 'id = ?', args: [otherGame.gameId]),
      1,
      reason: '不得误删其他小说的游戏',
    );
    expect(
      await count('chat_sessions',
          where: 'id = ?', args: [otherGame.sessionId]),
      1,
    );
    for (final url in sideUrls) {
      expect(await count('bookshelf', where: 'url = ?', args: [url]), 0);
      expect(
          await count('novel_chapters', where: 'novelUrl = ?', args: [url]), 0);
      expect(
          await count('chapter_cache', where: 'novelUrl = ?', args: [url]), 0);
    }
    expect(
        await count('novel_chapters', where: 'novelUrl = ?', args: [_mainUrl]),
        1,
        reason: '移出书架不清除已缓存主线章节');
    expect(
        await count('chapter_cache', where: 'novelUrl = ?', args: [_mainUrl]),
        1);
  });

  test('部分失败：最后删除小说行失败时，已删游戏与番外全部回滚，重试可成功', () async {
    final main = await seedMain();
    final game = await seedGame(main);
    final sideUrls = await seedSideStoryTree();
    await db.execute('''
      CREATE TRIGGER fail_main_delete
      BEFORE DELETE ON bookshelf
      WHEN OLD.url = '$_mainUrl' AND OLD.isSideStory = 0
      BEGIN
        SELECT RAISE(ABORT, 'injected delete failure');
      END
    ''');

    final notifier = container.read(bookshelfMutationProvider.notifier);
    await expectLater(
      notifier.removeNovelCascade(main),
      throwsA(isA<DatabaseException>()),
    );

    expect(await count('bookshelf', where: 'url = ?', args: [_mainUrl]), 1);
    expect(await count('text_games', where: 'id = ?', args: [game.gameId]), 1);
    expect(
      await count('chat_sessions', where: 'id = ?', args: [game.sessionId]),
      1,
    );
    expect(
      await count('chat_messages',
          where: 'sessionId = ?', args: [game.sessionId]),
      1,
    );
    for (final url in sideUrls) {
      expect(await count('bookshelf', where: 'url = ?', args: [url]), 1);
      expect(
          await count('novel_chapters', where: 'novelUrl = ?', args: [url]), 1);
      expect(
          await count('chapter_cache', where: 'novelUrl = ?', args: [url]), 1);
    }

    await db.execute('DROP TRIGGER fail_main_delete');
    await notifier.removeNovelCascade(main);
    expect(await count('bookshelf', where: 'url = ?', args: [_mainUrl]), 0);
    expect(await count('text_games', where: 'id = ?', args: [game.gameId]), 0);
    for (final url in sideUrls) {
      expect(await count('bookshelf', where: 'url = ?', args: [url]), 0);
    }
  });

  test('绑定查询失败：fail-closed，不弹删除确认所需空结果也不改任何数据', () async {
    final main = await seedMain();
    await seedGame(main);
    final sideUrls = await seedSideStoryTree();
    await db.execute('DROP TABLE text_games');

    final notifier = container.read(bookshelfMutationProvider.notifier);
    await expectLater(
        notifier.boundGames(main), throwsA(isA<DatabaseException>()));
    await expectLater(
      notifier.removeNovelCascade(main),
      throwsA(isA<DatabaseException>()),
    );

    expect(await count('bookshelf', where: 'url = ?', args: [_mainUrl]), 1);
    for (final url in sideUrls) {
      expect(await count('bookshelf', where: 'url = ?', args: [url]), 1);
    }
  });
}
