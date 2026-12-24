import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/models/novel.dart';
import 'package:novel_app/utils/shelf_filter.dart';

/// 书架筛选/排序纯逻辑单测（UI 2.0 P3）
void main() {
  Novel novel(
    String title,
    String url, {
    int? lastReadChapterIndex,
    int? lastReadTime,
  }) {
    return Novel(
      title: title,
      author: '作者$title',
      url: url,
      lastReadChapterIndex: lastReadChapterIndex,
      lastReadTime: lastReadTime,
    );
  }

  final novels = [
    novel('雾江渡棺', 'custom://custom_novel_1', lastReadChapterIndex: 2),
    novel('长街灯影', 'https://site-a.example.com/book/2', lastReadChapterIndex: 1),
    novel('山河故人', 'https://site-b.example.com/book/3'),
    novel('读完的一本', 'https://site-a.example.com/book/4',
        lastReadChapterIndex: 8),
  ];

  // 章节总数：长街灯影 8 章（读到 1 = 在读）、读完的一本 8 章（读完）、其余无总数
  const totals = {
    'custom://custom_novel_1': 0,
    'https://site-a.example.com/book/2': 8,
    'https://site-b.example.com/book/3': 0,
    'https://site-a.example.com/book/4': 8,
  };

  test('一次派生同时输出可见列表、章节总数与各筛选计数', () {
    final view = deriveShelfView(
      novels: novels,
      filter: const ShelfFilter.reading(),
      sort: ShelfSort.recent,
      query: '长街',
      lastReadTimes: const {'https://site-a.example.com/book/2': 100},
      totals: totals,
      countedFilters: const [
        ShelfFilter.all(),
        ShelfFilter.original(),
        ShelfFilter.reading(),
        ShelfFilter.finished(),
        ShelfFilter.site('site-a.example.com'),
      ],
    );

    expect(view.totalCount, 4);
    expect(view.visible.map((n) => n.title), ['长街灯影']);
    expect(view.totals, totals);
    expect(view.countOf(const ShelfFilter.all()), 4);
    expect(view.countOf(const ShelfFilter.original()), 1);
    expect(view.countOf(const ShelfFilter.reading()), 1);
    expect(view.countOf(const ShelfFilter.finished()), 1);
    expect(view.countOf(const ShelfFilter.site('site-a.example.com')), 2);
  });

  test('原创筛选：只留 custom:// 前缀', () {
    final out = applyShelfView(
      novels: novels,
      filter: const ShelfFilter.original(),
      sort: ShelfSort.title,
      query: '',
      lastReadTimes: const {},
      totals: totals,
    );
    expect(out.map((n) => n.title), ['雾江渡棺']);
  });

  test('站点筛选：按 URL host 匹配', () {
    final out = applyShelfView(
      novels: novels,
      filter: const ShelfFilter.site('site-a.example.com'),
      sort: ShelfSort.title,
      query: '',
      lastReadTimes: const {},
      totals: totals,
    );
    expect(out, hasLength(2));
    expect(out.every((n) => n.url.contains('site-a')), isTrue);
  });

  test('在读：有记录且 0 < 进度 < 100%', () {
    final out = applyShelfView(
      novels: novels,
      filter: const ShelfFilter.reading(),
      sort: ShelfSort.title,
      query: '',
      lastReadTimes: const {},
      totals: totals,
    );
    expect(out.map((n) => n.title), ['长街灯影']);
  });

  test('只读第 1 章（index=0 且有 lastReadTime）→ 在读，不是未开始', () {
    final onlyFirst = novel('只读一章', 'https://site-a.example.com/book/5',
        lastReadChapterIndex: 0, lastReadTime: 1000);
    expect(hasReadingRecord(onlyFirst), isTrue);
    expect(readPercent(onlyFirst, 8), closeTo(1 / 8, 1e-9));
    expect(
      matchesShelfFilter(onlyFirst, const ShelfFilter.reading(), 8),
      isTrue,
    );
  });

  test('最后一章 index=total-1 → 进度 100%，进入读完', () {
    final l = novel('读到末章', 'https://site-a.example.com/book/6',
        lastReadChapterIndex: 7, lastReadTime: 1000);
    expect(readPercent(l, 8), 1.0);
    expect(matchesShelfFilter(l, const ShelfFilter.finished(), 8), isTrue);
  });

  test('读完：进度 ≥ 100%', () {
    final out = applyShelfView(
      novels: novels,
      filter: const ShelfFilter.finished(),
      sort: ShelfSort.title,
      query: '',
      lastReadTimes: const {},
      totals: totals,
    );
    expect(out.map((n) => n.title), ['读完的一本']);
  });

  test('搜索：书名或作者包含关键词（大小写不敏感）', () {
    final out = applyShelfView(
      novels: novels,
      filter: const ShelfFilter.all(),
      sort: ShelfSort.title,
      query: '雾江',
      lastReadTimes: const {},
      totals: totals,
    );
    expect(out.map((n) => n.title), ['雾江渡棺']);
  });

  test('排序 recent：lastReadTime 降序，无记录靠后', () {
    final out = applyShelfView(
      novels: novels,
      filter: const ShelfFilter.all(),
      sort: ShelfSort.recent,
      query: '',
      lastReadTimes: const {
        'https://site-a.example.com/book/4': 900,
        'custom://custom_novel_1': 500,
      },
      totals: totals,
    );
    expect(out.map((n) => n.title).toList(), ['读完的一本', '雾江渡棺', '山河故人', '长街灯影'],
        reason: '有记录的按 lastReadTime 降序在前，无记录 tie 按书名');
  });

  test('排序 title：按书名 compareTo', () {
    final out = applyShelfView(
      novels: novels,
      filter: const ShelfFilter.all(),
      sort: ShelfSort.title,
      query: '',
      lastReadTimes: const {},
      totals: totals,
    );
    final titles = out.map((n) => n.title).toList()..sort();
    expect(out.map((n) => n.title).toList(), titles);
  });
}
