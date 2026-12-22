/// v59 迁移测试：reader_marks（划词标注）+ reader_bookmarks（阅读书签）
///
/// 验证：
/// - 升级路径 v58 → v59：两张表被创建（v58 时不存在）
/// - 新装路径：reader_bookmarks UNIQUE(novelUrl, chapterUrl) 约束生效
/// - 索引存在（marks 的 chapter/novel 两个索引）
/// - 旧段落标注搬运：kind='note'、整段哨兵 0/0、章序号尽力回填，
///   且迁移重跑幂等（repair 会重跑全部 case，重复执行不得翻倍）
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/database/database_migrations.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<Database> openAtVersion(int version) => openDatabase(
        inMemoryDatabasePath,
        version: version,
        singleInstance: false,
        onCreate: (db, v) async {
          await DatabaseMigrations.createV1Tables(db);
          await DatabaseMigrations.upgrade(db, 1, v);
        },
      );

  test('升级路径 v58 → v59：两张表被创建', () async {
    final db = await openAtVersion(58);
    for (final table in ['reader_marks', 'reader_bookmarks']) {
      final before = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name = ?",
        [table],
      );
      expect(before, isEmpty, reason: 'v58 时 $table 不应存在');
    }

    await DatabaseMigrations.upgrade(db, 58, DatabaseMigrations.currentVersion);

    for (final table in ['reader_marks', 'reader_bookmarks']) {
      final after = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name = ?",
        [table],
      );
      expect(after, hasLength(1), reason: '升级后 $table 应存在');
    }
    await db.close();
  });

  test('新装路径：reader_bookmarks UNIQUE(novelUrl, chapterUrl) 生效', () async {
    final db = await openAtVersion(DatabaseMigrations.currentVersion);
    Map<String, dynamic> bmRow({
      String chapterUrl = 'ch-1',
      int paragraphIndex = 3,
    }) =>
        {
          'novelUrl': 'n1',
          'chapterUrl': chapterUrl,
          'chapterIndex': 0,
          'paragraphIndex': paragraphIndex,
          'ratio': 0.5,
          'chapterTitle': '第一章',
          'createdAt': 1000,
        };

    await db.insert('reader_bookmarks', bmRow());
    // 同章重复插入（不同锚点）触发 UNIQUE
    expect(
      () => db.insert('reader_bookmarks', bmRow(paragraphIndex: 9)),
      throwsA(anything),
    );
    // 不同章可插入
    await db.insert('reader_bookmarks', bmRow(chapterUrl: 'ch-2'));

    final rows = await db.query('reader_bookmarks');
    expect(rows, hasLength(2));
    await db.close();
  });

  test('新装路径：reader_marks 两个索引存在', () async {
    final db = await openAtVersion(DatabaseMigrations.currentVersion);
    final indexes = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='index' "
      "AND tbl_name = 'reader_marks' AND name IS NOT NULL",
    );
    final names = indexes.map((r) => r['name'] as String).toSet();
    expect(names, containsAll(<String>[
      'idx_reader_marks_chapter',
      'idx_reader_marks_novel',
    ]));
    await db.close();
  });

  test('旧段落标注搬运：kind=note、整段哨兵、章序号回填', () async {
    final db = await openAtVersion(58);

    // 造 v58 环境：一条章节元数据 + 两条旧标注（其中一条章节缺元数据）
    await db.insert('novel_chapters', {
      'novelUrl': 'n1',
      'chapterUrl': 'ch-1',
      'title': '第一章',
      'chapterIndex': 2,
    });
    await db.insert('paragraph_annotations', {
      'novelUrl': 'n1',
      'chapterUrl': 'ch-1',
      'paragraphIndex': 5,
      'paragraphPreview': '这段写得真好',
      'content': '伏笔标记',
      'createdAt': 1000,
      'updatedAt': 2000,
    });
    await db.insert('paragraph_annotations', {
      'novelUrl': 'n1',
      'chapterUrl': 'ch-unknown',
      'paragraphIndex': 0,
      'paragraphPreview': '',
      'content': '无章节元数据的标注',
      'createdAt': 3000,
      'updatedAt': 3000,
    });

    await DatabaseMigrations.upgrade(db, 58, DatabaseMigrations.currentVersion);

    final marks = await db.query('reader_marks',
        orderBy: 'paragraphIndex ASC');
    expect(marks, hasLength(2));
    // paragraphIndex ASC：0 = ch-unknown（空预览），5 = ch-1
    expect(marks[0]['chapterUrl'], 'ch-unknown');
    expect(marks[0]['chapterIndex'], 0, reason: '查不到章节元数据时落 0');
    expect(marks[1]['kind'], 'note');
    expect(marks[1]['selectedText'], '这段写得真好');
    expect(marks[1]['note'], '伏笔标记');
    expect(marks[1]['selStart'], 0, reason: '旧数据 = 整段哨兵 0/0');
    expect(marks[1]['selEnd'], 0);
    expect(marks[1]['chapterIndex'], 2, reason: '章序号从 novel_chapters 回填');

    // 幂等：同一迁移段重跑（repair 场景）不得翻倍
    await DatabaseMigrations.upgrade(db, 58, DatabaseMigrations.currentVersion);
    final again = await db.query('reader_marks');
    expect(again, hasLength(2), reason: '搬运必须幂等');
    await db.close();
  });
}
