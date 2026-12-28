/// 回归：目录串书后永远治不好——cacheNovelChapters 只增不删
///
/// 现象：别的小说的章节一旦被错误写进某本小说的 novel_chapters（URL 键错位 /
/// headless 串页），之后无论刷新目录还是重新「添加小说」都只做 upsert，
/// 旧行永不清理，并按 chapterIndex 与本小说的章节交错——目录里一直混着
/// 其他小说。
///
/// 修复：以本次抓取的目录为准。站点章节 upsert；库中本次未返回、且非用户
/// 插入的**目录项**视为站点已下架，从 novel_chapters 移除。
///
/// 只移除目录项，不动正文缓存与划词标注/书签等个人数据（比手动删章保守，
/// 与「清除缓存」保留个人数据同一原则）：抓取偶发截断（列表 AJAX 未加载完）
/// 时目录暂时变短但可自愈，不会把离线正文和个人数据一起抹掉。
///
/// 运行（仓库根目录）：
///   flutter test test/bug/chapter_list_refresh_prunes_stale_test.dart
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/database/database_connection.dart';
import 'package:novel_app/models/chapter.dart';
import 'package:novel_app/repositories/chapter_repository.dart';
import 'package:novel_app/repositories/chapter_version_repository.dart';
import 'package:novel_app/repositories/paragraph_annotation_repository.dart';
import 'package:novel_app/repositories/reader_bookmark_repository.dart';
import 'package:novel_app/repositories/reader_mark_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers/in_memory_db.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  const novelUrl = 'https://example.com/book/n';
  const own1 = '$novelUrl/1.html';
  const own2 = '$novelUrl/2.html';
  const own3 = '$novelUrl/3.html';
  // 被错误写进本书目录的另一本小说的章节
  const foreign1 = 'https://example.com/book/x/1.html';
  const foreign2 = 'https://example.com/book/x/2.html';

  late Database db;
  late ChapterRepository repo;

  setUp(() async {
    db = await setupInMemoryDb();
    final conn = DatabaseConnection.forTesting(db);
    repo = ChapterRepository(
      dbConnection: conn,
      versionRepo: ChapterVersionRepository(dbConnection: conn),
      annotationRepo: ParagraphAnnotationRepository(dbConnection: conn),
      readerMarkRepo: ReaderMarkRepository(dbConnection: conn),
      readerBookmarkRepo: ReaderBookmarkRepository(dbConnection: conn),
    );
  });

  tearDown(() => db.close());

  Future<void> seedContaminated() async {
    // 直接写库构造历史污染数据（旧实现只增不删时留下的现场）：本书站点章节
    // 与另一本小说的章节按序号交错
    Future<void> insertChapter(String url, String title, int index) =>
        db.insert(
          'novel_chapters',
          {
            'novelUrl': novelUrl,
            'chapterUrl': url,
            'title': title,
            'chapterIndex': index,
            'isUserInserted': 0,
          },
        );

    await insertChapter(own1, '第一章', 0);
    await insertChapter(foreign1, '别书第一章', 1);
    await insertChapter(own2, '第二章', 2);
    await insertChapter(foreign2, '别书第二章', 3);
    await insertChapter(own3, '第三章', 4);
    // 用户自己插入的章节
    await repo.createCustomChapterWithShift(novelUrl, '我的番外', '自写正文');

    // 串书章节上已有正文缓存与个人数据
    await db.insert('chapter_cache', {
      'novelUrl': novelUrl,
      'chapterUrl': foreign1,
      'title': '别书第一章',
      'content': '别书正文',
      'chapterIndex': 0,
      'cachedAt': 1000,
    });
    await db.insert('chapter_cache', {
      'novelUrl': novelUrl,
      'chapterUrl': own1,
      'title': '第一章',
      'content': '本书正文',
      'chapterIndex': 0,
      'cachedAt': 1000,
    });
    await db.insert('reader_marks', {
      'novelUrl': novelUrl,
      'chapterUrl': foreign1,
      'chapterIndex': 0,
      'paragraphIndex': 0,
      'selectedText': '别书正文',
      'kind': 'note',
      'note': 'n',
      'createdAt': 1000,
      'updatedAt': 1000,
    });
    await db.insert('reader_bookmarks', {
      'novelUrl': novelUrl,
      'chapterUrl': foreign1,
      'chapterIndex': 0,
      'chapterTitle': '别书第一章',
      'createdAt': 1000,
    });
  }

  Future<List<Map<String, Object?>>> novelChapters() => db.query(
        'novel_chapters',
        where: 'novelUrl = ?',
        whereArgs: [novelUrl],
        orderBy: 'chapterIndex ASC',
      );

  test('重新拉取目录后，混入的其他小说章节被清掉，本书章节与用户章节保留', () async {
    await seedContaminated();
    expect(await novelChapters(), hasLength(6), reason: '前置：目录已被污染');

    await repo.cacheNovelChapters(novelUrl, [
      Chapter(title: '第一章', url: own1, chapterIndex: 0),
      Chapter(title: '第二章', url: own2, chapterIndex: 1),
      Chapter(title: '第三章', url: own3, chapterIndex: 2),
    ]);

    final rows = await novelChapters();
    expect(
      rows.map((r) => r['chapterUrl']),
      [own1, own2, own3, anything],
      reason: '站点章节按抓取顺序在前，用户插入章节保留在后',
    );
    final userRow = rows.last;
    expect(userRow['isUserInserted'], 1);
    expect(userRow['title'], '我的番外');
    expect(
      rows.map((r) => r['chapterIndex']),
      [0, 1, 2, 3],
      reason: '清理后序号连续',
    );

    // 串书章节的目录项已移除；正文缓存与个人数据保留（可恢复、不静默删用户数据）
    final cacheUrls = (await db.query('chapter_cache', columns: ['chapterUrl']))
        .map((r) => r['chapterUrl']);
    expect(cacheUrls, containsAll([own1, foreign1]));
    expect(
      await db.query('reader_marks',
          where: 'chapterUrl = ?', whereArgs: [foreign1]),
      hasLength(1),
      reason: '划词标注是用户数据，刷新目录不得删除',
    );
    expect(
      await db.query('reader_bookmarks',
          where: 'chapterUrl = ?', whereArgs: [foreign1]),
      hasLength(1),
      reason: '书签是用户数据，刷新目录不得删除',
    );
  });

  test('被移除的目录项重新出现在抓取结果里时自动恢复（偶发截断可自愈）', () async {
    await seedContaminated();

    // 偶发截断：只抓到第一章
    await repo.cacheNovelChapters(novelUrl, [
      Chapter(title: '第一章', url: own1, chapterIndex: 0),
    ]);
    expect(
        (await novelChapters()).map((r) => r['chapterUrl']), [own1, anything]);

    // 下一次完整抓取：其余章节回来，已缓存正文仍然标记为已缓存
    await repo.cacheNovelChapters(novelUrl, [
      Chapter(title: '第一章', url: own1, chapterIndex: 0),
      Chapter(title: '第二章', url: own2, chapterIndex: 1),
      Chapter(title: '第三章', url: own3, chapterIndex: 2),
    ]);
    final restored = await repo.getCachedNovelChapters(novelUrl);
    expect(restored, hasLength(4));
    expect(restored.first.isCached, isTrue, reason: '正文缓存未被删除');
    expect(
      restored.map((c) => c.url),
      containsAll([own1, own2, own3]),
    );
    expect(
      restored.map((c) => c.chapterIndex),
      [0, 1, 2, 3],
      reason: '恢复后序号连续',
    );
  });

  test('空列表不下结论：不删任何章节', () async {
    const otherNovel = 'https://example.com/book/x';
    await repo.cacheNovelChapters(otherNovel, [
      Chapter(title: '别书第一章', url: foreign1, chapterIndex: 0),
    ]);
    await repo.cacheNovelChapters(novelUrl, [
      Chapter(title: '第一章', url: own1, chapterIndex: 0),
    ]);

    await repo.cacheNovelChapters(novelUrl, []);

    expect(
      (await novelChapters()).map((r) => r['chapterUrl']),
      [own1],
      reason: '空列表不能被当成「站点已无章节」而清空目录',
    );
    expect(
      await db.query('novel_chapters',
          where: 'novelUrl = ?', whereArgs: [otherNovel]),
      hasLength(1),
    );
  });

  test('目录未变化时重复写入不删任何章节', () async {
    await repo.cacheNovelChapters(novelUrl, [
      Chapter(title: '第一章', url: own1, chapterIndex: 0),
      Chapter(title: '第二章', url: own2, chapterIndex: 1),
    ]);

    await repo.cacheNovelChapters(novelUrl, [
      Chapter(title: '第一章', url: own1, chapterIndex: 0),
      Chapter(title: '第二章', url: own2, chapterIndex: 1),
    ]);

    final rows = await novelChapters();
    expect(rows.map((r) => r['chapterUrl']), [own1, own2]);
  });
}
