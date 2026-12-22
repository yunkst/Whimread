import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/database/database_connection.dart';
import 'package:novel_app/models/reader_bookmark.dart';
import 'package:novel_app/repositories/reader_bookmark_repository.dart';

import '../../helpers/test_database_setup.dart';

/// ReaderBookmarkRepository 集成测试
///
/// 验证按章 toggle 语义：UNIQUE(novelUrl, chapterUrl) 下 upsert=更新锚点、
/// deleteForChapter=移除、列表排序
void main() {
  late ReaderBookmarkRepository repo;

  const novelUrl = 'https://example.com/book/1';

  setUp(() async {
    final db = await TestDatabaseSetup.createInMemoryDatabase();
    final connection = DatabaseConnection.forTesting(db);
    repo = ReaderBookmarkRepository(dbConnection: connection);
  });

  ReaderBookmark bm(
    int chapterIndex, {
    String chapterUrl = 'ch-1',
    int paragraphIndex = 3,
    double ratio = 0.5,
    String title = '第一章',
  }) {
    return ReaderBookmark(
      novelUrl: novelUrl,
      chapterUrl: chapterUrl,
      chapterIndex: chapterIndex,
      paragraphIndex: paragraphIndex,
      ratio: ratio,
      chapterTitle: title,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  test('getForChapter：未加书签返回 null，加入后返回锚点', () async {
    expect(await repo.getForChapter(novelUrl, 'ch-1'), isNull);

    await repo.upsert(bm(0));
    final got = await repo.getForChapter(novelUrl, 'ch-1');
    expect(got, isNotNull);
    expect(got!.paragraphIndex, 3);
    expect(got.ratio, 0.5);
    expect(got.chapterTitle, '第一章');
  });

  test('同章重复 upsert = 更新锚点而非新增（toggle 语义）', () async {
    await repo.upsert(bm(0, paragraphIndex: 3, ratio: 0.5));
    await repo.upsert(bm(0, paragraphIndex: 12, ratio: 0.8));

    final list = await repo.getForNovel(novelUrl);
    expect(list, hasLength(1), reason: '一章一条');
    expect(list.first.paragraphIndex, 12, reason: '锚点应更新为最新位置');
    expect(list.first.ratio, 0.8);
  });

  test('getForNovel 按章序号升序', () async {
    await repo.upsert(bm(2, chapterUrl: 'ch-3', title: '第三章'));
    await repo.upsert(bm(0, chapterUrl: 'ch-1', title: '第一章'));

    final list = await repo.getForNovel(novelUrl);
    expect(list.map((b) => b.chapterIndex).toList(), [0, 2]);
    expect(list.first.chapterTitle, '第一章');
  });

  test('deleteForChapter 移除后按钮态回到未加书签', () async {
    await repo.upsert(bm(0));
    expect(await repo.deleteForChapter(novelUrl, 'ch-1'), 1);
    expect(await repo.getForChapter(novelUrl, 'ch-1'), isNull);
    expect(await repo.deleteForChapter(novelUrl, 'ch-1'), 0,
        reason: '重复移除幂等');
  });

  test('deleteByNovel 清空整本', () async {
    await repo.upsert(bm(0));
    await repo.upsert(bm(1, chapterUrl: 'ch-2', title: '第二章'));

    expect(await repo.deleteByNovel(novelUrl), 2);
    expect(await repo.getForNovel(novelUrl), isEmpty);
  });
}
