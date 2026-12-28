/// 数据安全回归测试（2026-12-23 质量评审修复）
///
/// 1. repair() 不得清空 chat_messages / character_relationships
/// 2. v59 旧标注搬迁移后，删除迁移结果再 repair 不得让旧笔记复活
/// 3. 清除缓存只删 chapter_cache，保留划词标注/书签
/// 4. 删章清理关联标注/书签/版本并回排 chapterIndex；重排同步各表快照
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/database/database_connection.dart';
import 'package:novel_app/core/database/database_migrations.dart';
import 'package:novel_app/models/chapter.dart';
import 'package:novel_app/repositories/chapter_repository.dart';
import 'package:novel_app/repositories/chapter_version_repository.dart';
import 'package:novel_app/repositories/paragraph_annotation_repository.dart';
import 'package:novel_app/repositories/reader_bookmark_repository.dart';
import 'package:novel_app/repositories/reader_mark_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../helpers/in_memory_db.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('repair() 保留 chat_messages 与 character_relationships 数据', () async {
    final db = await setupInMemoryDb();
    addTearDown(db.close);

    await db.insert('chat_sessions', {
      'scenarioId': 'writing',
      'title': '测试会话',
      'createdAt': 1000,
      'updatedAt': 1000,
    });
    await db.insert('chat_messages', {
      'sessionId': 1,
      'role': 'user',
      'content': '你好',
      'timestamp': 1000,
      'agentMsgIndex': 0,
    });
    await db.insert('characters', {
      'novelUrl': 'https://example.com/book',
      'name': '甲',
      'createdAt': 1000,
    });
    await db.insert('characters', {
      'novelUrl': 'https://example.com/book',
      'name': '乙',
      'createdAt': 1000,
    });
    await db.insert('character_relationships', {
      'source_character_id': 1,
      'target_character_id': 2,
      'relation_type': 'friend',
      'start_chapter': 0,
      'novel_url': 'https://example.com/book',
      'created_at': 1000,
    });

    await DatabaseMigrations.repair(db);

    expect(
      (await db.query('chat_messages')).length,
      1,
      reason: 'repair 不得 DROP 清空当前版本聊天记录',
    );
    expect(
      (await db.query('character_relationships')).length,
      1,
      reason: 'repair 不得 DROP 清空人物关系数据',
    );
  });

  test('v59 迁移后删除标注再 repair：旧笔记不复活', () async {
    final db = await openDatabase(
      inMemoryDatabasePath,
      version: 58,
      singleInstance: false,
      onCreate: (db, v) async {
        await DatabaseMigrations.createV1Tables(db);
        await DatabaseMigrations.upgrade(db, 1, 58);
      },
    );
    addTearDown(db.close);

    await db.insert('paragraph_annotations', {
      'novelUrl': 'n1',
      'chapterUrl': 'ch-1',
      'paragraphIndex': 0,
      'paragraphPreview': '旧笔记',
      'content': '内容',
      'createdAt': 1000,
      'updatedAt': 1000,
    });
    await DatabaseMigrations.upgrade(db, 58, 59);
    expect((await db.query('reader_marks')).length, 1);

    // 用户删除迁移后的标注；旧 paragraph_annotations 行仍保留在库中。
    await db.delete('reader_marks');
    await DatabaseMigrations.repair(db);

    expect(
      await db.query('reader_marks'),
      isEmpty,
      reason: 'repair 重放 v59 不得把已删除的旧笔记重新搬入',
    );
  });

  test('清除缓存只删章节正文，保留划词标注与书签', () async {
    final db = await setupInMemoryDb();
    addTearDown(db.close);
    final conn = DatabaseConnection.forTesting(db);
    final chapterRepo = ChapterRepository(
      dbConnection: conn,
      versionRepo: ChapterVersionRepository(dbConnection: conn),
      annotationRepo: ParagraphAnnotationRepository(dbConnection: conn),
      readerMarkRepo: ReaderMarkRepository(dbConnection: conn),
      readerBookmarkRepo: ReaderBookmarkRepository(dbConnection: conn),
    );

    const novelUrl = 'https://example.com/main';
    const chapterUrl = 'https://example.com/main/1';
    await db.insert('chapter_cache', {
      'novelUrl': novelUrl,
      'chapterUrl': chapterUrl,
      'title': '第一章',
      'content': '正文',
      'chapterIndex': 0,
      'cachedAt': 1000,
    });
    await db.insert('reader_marks', {
      'novelUrl': novelUrl,
      'chapterUrl': chapterUrl,
      'chapterIndex': 0,
      'paragraphIndex': 0,
      'selStart': 0,
      'selEnd': 2,
      'selectedText': '正文',
      'kind': 'hl',
      'note': '',
      'createdAt': 1000,
      'updatedAt': 1000,
    });
    await db.insert('reader_bookmarks', {
      'novelUrl': novelUrl,
      'chapterUrl': chapterUrl,
      'chapterIndex': 0,
      'paragraphIndex': 0,
      'ratio': 0,
      'chapterTitle': '第一章',
      'createdAt': 1000,
    });

    await chapterRepo.deleteCachedChapters(novelUrl);

    expect(await db.query('chapter_cache'), isEmpty);
    expect(await db.query('reader_marks'), hasLength(1));
    expect(await db.query('reader_bookmarks'), hasLength(1));
  });

  test('删章清理关联数据并回排 chapterIndex；重排同步各表快照', () async {
    final db = await setupInMemoryDb();
    addTearDown(db.close);
    final conn = DatabaseConnection.forTesting(db);
    final chapterRepo = ChapterRepository(
      dbConnection: conn,
      versionRepo: ChapterVersionRepository(dbConnection: conn),
      annotationRepo: ParagraphAnnotationRepository(dbConnection: conn),
      readerMarkRepo: ReaderMarkRepository(dbConnection: conn),
      readerBookmarkRepo: ReaderBookmarkRepository(dbConnection: conn),
    );

    const novelUrl = 'https://example.com/main';
    for (var i = 0; i < 3; i++) {
      final url = '$novelUrl/${i + 1}';
      await db.insert('novel_chapters', {
        'novelUrl': novelUrl,
        'chapterUrl': url,
        'title': '第${i + 1}章',
        'chapterIndex': i,
      });
      await db.insert('chapter_cache', {
        'novelUrl': novelUrl,
        'chapterUrl': url,
        'title': '第${i + 1}章',
        'content': '正文',
        'chapterIndex': i,
        'cachedAt': 1000,
      });
      await db.insert('reader_marks', {
        'novelUrl': novelUrl,
        'chapterUrl': url,
        'chapterIndex': i,
        'paragraphIndex': 0,
        'selectedText': '正文',
        'kind': 'note',
        'note': 'n',
        'createdAt': 1000,
        'updatedAt': 1000,
      });
      await db.insert('reader_bookmarks', {
        'novelUrl': novelUrl,
        'chapterUrl': url,
        'chapterIndex': i,
        'chapterTitle': '第${i + 1}章',
        'createdAt': 1000,
      });
      await db.insert('chapter_versions', {
        'chapterUrl': url,
        'content': '旧正文',
        'source': 'edit',
        'createdAt': 1000,
      });
      await db.insert('paragraph_annotations', {
        'novelUrl': novelUrl,
        'chapterUrl': url,
        'paragraphIndex': 0,
        'content': 'c',
        'createdAt': 1000,
        'updatedAt': 1000,
      });
    }

    // 删除第二章
    await chapterRepo.deleteChapterAndReindex(novelUrl, '$novelUrl/2');

    expect(
        await db.query('reader_marks',
            where: 'chapterUrl = ?', whereArgs: ['$novelUrl/2']),
        isEmpty);
    expect(
        await db.query('reader_bookmarks',
            where: 'chapterUrl = ?', whereArgs: ['$novelUrl/2']),
        isEmpty);
    expect(
        await db.query('chapter_versions',
            where: 'chapterUrl = ?', whereArgs: ['$novelUrl/2']),
        isEmpty);
    expect(
        await db.query('paragraph_annotations',
            where: 'chapterUrl = ?', whereArgs: ['$novelUrl/2']),
        isEmpty);

    // 原第三章应回排到 index=1（novel_chapters/cache/marks/bookmarks）
    final mark = await db.query('reader_marks',
        where: 'chapterUrl = ?', whereArgs: ['$novelUrl/3']);
    expect(mark.single['chapterIndex'], 1);
    final bookmark = await db.query('reader_bookmarks',
        where: 'chapterUrl = ?', whereArgs: ['$novelUrl/3']);
    expect(bookmark.single['chapterIndex'], 1);
    final cache = await db.query('chapter_cache',
        where: 'chapterUrl = ?', whereArgs: ['$novelUrl/3']);
    expect(cache.single['chapterIndex'], 1);

    // 重排：把 1 和 3 对调 → 3 变 0、1 变 1（四张表同步）
    await chapterRepo.updateChaptersOrder(novelUrl, [
      _chapter('$novelUrl/3', '第3章'),
      _chapter('$novelUrl/1', '第1章'),
    ]);
    final mark3 = await db.query('reader_marks',
        where: 'chapterUrl = ?', whereArgs: ['$novelUrl/3']);
    expect(mark3.single['chapterIndex'], 0);
    final mark1 = await db.query('reader_marks',
        where: 'chapterUrl = ?', whereArgs: ['$novelUrl/1']);
    expect(mark1.single['chapterIndex'], 1);
    final bm1 = await db.query('reader_bookmarks',
        where: 'chapterUrl = ?', whereArgs: ['$novelUrl/1']);
    expect(bm1.single['chapterIndex'], 1);
    final cache1 = await db.query('chapter_cache',
        where: 'chapterUrl = ?', whereArgs: ['$novelUrl/1']);
    expect(cache1.single['chapterIndex'], 1);
  });

  test('自定义章节追加使用 max+1，显式插入同步四表索引', () async {
    final db = await setupInMemoryDb();
    addTearDown(db.close);
    final conn = DatabaseConnection.forTesting(db);
    final repo = ChapterRepository(
      dbConnection: conn,
      versionRepo: ChapterVersionRepository(dbConnection: conn),
      annotationRepo: ParagraphAnnotationRepository(dbConnection: conn),
      readerMarkRepo: ReaderMarkRepository(dbConnection: conn),
      readerBookmarkRepo: ReaderBookmarkRepository(dbConnection: conn),
    );
    const novelUrl = 'https://example.com/index-fix';

    await repo.createCustomChapterWithShift(novelUrl, '第一章', '正文');
    await repo.createCustomChapterWithShift(novelUrl, '第二章', '正文');
    final appended = await db.query(
      'novel_chapters',
      where: 'novelUrl = ?',
      whereArgs: [novelUrl],
      orderBy: 'chapterIndex ASC',
    );
    expect(appended.map((row) => row['chapterIndex']), [0, 1]);

    final secondUrl = appended[1]['chapterUrl'] as String;
    await db.insert('reader_marks', {
      'novelUrl': novelUrl,
      'chapterUrl': secondUrl,
      'chapterIndex': 1,
      'paragraphIndex': 0,
      'selectedText': '正文',
      'kind': 'note',
      'note': 'n',
      'createdAt': 1000,
      'updatedAt': 1000,
    });
    await db.insert('reader_bookmarks', {
      'novelUrl': novelUrl,
      'chapterUrl': secondUrl,
      'chapterIndex': 1,
      'chapterTitle': '第二章',
      'createdAt': 1000,
    });

    await repo.createCustomChapterWithShift(novelUrl, '插入章', '正文', 1);

    final secondChapter = await db.query(
      'novel_chapters',
      where: 'chapterUrl = ?',
      whereArgs: [secondUrl],
    );
    final secondCache = await db.query(
      'chapter_cache',
      where: 'chapterUrl = ?',
      whereArgs: [secondUrl],
    );
    final secondMark = await db.query(
      'reader_marks',
      where: 'chapterUrl = ?',
      whereArgs: [secondUrl],
    );
    final secondBookmark = await db.query(
      'reader_bookmarks',
      where: 'chapterUrl = ?',
      whereArgs: [secondUrl],
    );
    expect(secondChapter.single['chapterIndex'], 2);
    expect(secondCache.single['chapterIndex'], 2);
    expect(secondMark.single['chapterIndex'], 2);
    expect(secondBookmark.single['chapterIndex'], 2);
  });

  test('缓存章节列表去重输入并同步重排四表索引', () async {
    final db = await setupInMemoryDb();
    addTearDown(db.close);
    final conn = DatabaseConnection.forTesting(db);
    final repo = ChapterRepository(
      dbConnection: conn,
      versionRepo: ChapterVersionRepository(dbConnection: conn),
      annotationRepo: ParagraphAnnotationRepository(dbConnection: conn),
      readerMarkRepo: ReaderMarkRepository(dbConnection: conn),
      readerBookmarkRepo: ReaderBookmarkRepository(dbConnection: conn),
    );
    const novelUrl = 'https://example.com/cache-fix';
    const firstUrl = '$novelUrl/1';
    const secondUrl = '$novelUrl/2';

    await repo.cacheNovelChapters(novelUrl, [
      Chapter(title: '第一章', url: firstUrl, chapterIndex: 0),
      Chapter(title: '第二章', url: secondUrl, chapterIndex: 1),
      Chapter(title: '第一章（更新）', url: firstUrl, chapterIndex: 0),
    ]);
    final chapters = await db.query(
      'novel_chapters',
      where: 'novelUrl = ?',
      whereArgs: [novelUrl],
      orderBy: 'chapterIndex ASC',
    );
    expect(chapters, hasLength(2));
    expect(chapters.first['title'], '第一章（更新）');
    expect(chapters.map((row) => row['chapterIndex']), [0, 1]);

    await db.insert('reader_marks', {
      'novelUrl': novelUrl,
      'chapterUrl': secondUrl,
      'chapterIndex': 99,
      'paragraphIndex': 0,
      'selectedText': '正文',
      'kind': 'note',
      'note': 'n',
      'createdAt': 1000,
      'updatedAt': 1000,
    });
    await db.insert('reader_bookmarks', {
      'novelUrl': novelUrl,
      'chapterUrl': secondUrl,
      'chapterIndex': 99,
      'chapterTitle': '第二章',
      'createdAt': 1000,
    });
    await repo.cacheNovelChapters(novelUrl, [
      Chapter(title: '第二章', url: secondUrl, chapterIndex: 0),
      Chapter(title: '第一章', url: firstUrl, chapterIndex: 1),
    ]);

    final mark = await db.query(
      'reader_marks',
      where: 'chapterUrl = ?',
      whereArgs: [secondUrl],
    );
    final bookmark = await db.query(
      'reader_bookmarks',
      where: 'chapterUrl = ?',
      whereArgs: [secondUrl],
    );
    expect(mark.single['chapterIndex'], 0);
    expect(bookmark.single['chapterIndex'], 0);
  });
}

Chapter _chapter(String url, String title) => Chapter(title: title, url: url);
