import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/database/database_connection.dart';
import 'package:novel_app/models/reader_mark.dart';
import 'package:novel_app/repositories/reader_mark_repository.dart';

import '../../helpers/test_database_setup.dart';

/// ReaderMarkRepository 集成测试
///
/// 使用真实内存数据库验证划词标注 CRUD、同键 upsert 幂等、清理
void main() {
  late ReaderMarkRepository repo;

  const novelUrl = 'https://example.com/book/1';
  const chapterUrl = 'https://example.com/book/1/chapter/1';

  setUp(() async {
    final db = await TestDatabaseSetup.createInMemoryDatabase();
    final connection = DatabaseConnection.forTesting(db);
    repo = ReaderMarkRepository(dbConnection: connection);
  });

  ReaderMark mark(
    int paragraphIndex, {
    int selStart = 10,
    int selEnd = 20,
    String selectedText = '刀背上有七道缺口',
    ReaderMarkKind kind = ReaderMarkKind.highlight,
    String note = '',
    String chapter = chapterUrl,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return ReaderMark(
      novelUrl: novelUrl,
      chapterUrl: chapter,
      chapterIndex: 0,
      paragraphIndex: paragraphIndex,
      selStart: selStart,
      selEnd: selEnd,
      selectedText: selectedText,
      kind: kind,
      note: note,
      createdAt: now,
      updatedAt: now,
    );
  }

  test('upsert 新增后可按章节查询（按段落序号升序）', () async {
    await repo.upsert(mark(5));
    await repo.upsert(mark(2));

    final list = await repo.getForChapter(chapterUrl);
    expect(list, hasLength(2));
    expect(list.map((m) => m.paragraphIndex).toList(), [2, 5]);
    expect(list.first.id, isNotNull);
  });

  test('同章同段同选区同类型 upsert = 更新而非新增', () async {
    await repo.upsert(mark(3, note: ''));
    await repo.upsert(mark(3, note: '补充的想法'));

    final list = await repo.getForChapter(chapterUrl);
    expect(list, hasLength(1), reason: '同键重复写入应合并为一条');
    expect(list.first.note, '补充的想法');
  });

  test('同段不同选区 / 同选区不同类型 = 两条独立标注', () async {
    await repo.upsert(mark(3,
        selStart: 10,
        selEnd: 20,
        selectedText: '刀背上有七道缺口',
        kind: ReaderMarkKind.highlight));
    await repo.upsert(mark(3,
        selStart: 10,
        selEnd: 20,
        selectedText: '刀背上有七道缺口',
        kind: ReaderMarkKind.note,
        note: '这句是线索'));
    await repo.upsert(mark(3,
        selStart: 30,
        selEnd: 40,
        selectedText: '另一句',
        kind: ReaderMarkKind.highlight));

    final list = await repo.getForChapter(chapterUrl);
    expect(list, hasLength(3));
  });

  test('getForNovel 跨章查询按章序号、段落序号排序', () async {
    await repo.upsert(mark(1, chapter: 'ch-b')); // 章序号默认 0
    await repo.upsert(
        mark(0, chapter: 'ch-a', selStart: 0, selEnd: 5, selectedText: 'x'));
    // 重新 upsert 同一条携带章序号 2（同键更新语义）
    final now = DateTime.now().millisecondsSinceEpoch;
    await repo.upsert(ReaderMark(
      novelUrl: novelUrl,
      chapterUrl: 'ch-a',
      chapterIndex: 2,
      paragraphIndex: 0,
      selStart: 0,
      selEnd: 5,
      selectedText: 'x',
      kind: ReaderMarkKind.highlight,
      createdAt: now,
      updatedAt: now,
    ));

    final list = await repo.getForNovel(novelUrl);
    expect(list, hasLength(2));
    expect(list.first.chapterUrl, 'ch-b', reason: '章序号 0 排在 2 前');
    expect(list.last.chapterUrl, 'ch-a');
  });

  test('updateNote 只改批注并刷新 updatedAt', () async {
    final id = await repo.upsert(mark(4, note: '初稿'));
    final before = await repo.getForChapter(chapterUrl);
    await Future<void>.delayed(const Duration(milliseconds: 5));

    await repo.updateNote(id, '改后的想法');
    final after = await repo.getForChapter(chapterUrl);
    expect(after.first.note, '改后的想法');
    expect(after.first.updatedAt, greaterThanOrEqualTo(before.first.updatedAt));
  });

  test('条件删除只消费启动快照，保留新增与已修改标注', () async {
    final first = await repo.upsert(mark(1, note: '原始想法'));
    final second = await repo.upsert(mark(2));
    final snapshot = await repo.getForChapter(chapterUrl);

    await repo.updateNote(first, '改写期间用户补充的新想法');
    await repo.upsert(mark(3, note: '改写期间新增'));

    final deleted = await repo.deleteSnapshotForChapter(chapterUrl, snapshot);
    expect(deleted, 1, reason: '只有 id 与 updatedAt 都未变的第二条被消费');
    final remaining = await repo.getForChapter(chapterUrl);
    expect(remaining.map((m) => m.paragraphIndex).toList(), [1, 3]);
    expect(remaining.first.note, '改写期间用户补充的新想法');
    expect(remaining.any((m) => m.id == second), isFalse);
  });

  test('delete / deleteByChapter / deleteByNovel', () async {
    final id = await repo.upsert(mark(0));
    await repo.upsert(mark(1));
    await repo.upsert(mark(2, chapter: 'ch-other'));

    expect(await repo.delete(id), 1);
    expect(await repo.getForChapter(chapterUrl), hasLength(1));

    expect(await repo.deleteByChapter(chapterUrl), 1);

    expect(await repo.deleteByNovel(novelUrl), 1);
    expect(await repo.getForNovel(novelUrl), isEmpty);
  });
}
