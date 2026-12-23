import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/models/novel.dart';
import 'package:novel_app/utils/shelf_filter.dart';

/// 书架筛选/排序纯逻辑单测（UI 2.0 P3）
void main() {
  Novel novel(
    String title,
    String url, {
    int? lastReadChapterIndex,
  }) {
    return Novel(
      title: title,
      author: '作者$title',
      url: url,
      lastReadChapterIndex: lastReadChapterIndex,
    );
  }

  final novels = [
    novel('雾江渡棺', 'custom://custom_novel_1', lastReadChapterIndex: 2),
    novel('长街灯影', 'https://site-a.example.com/book/2', lastReadChapterIndex: 1),
    novel('山河故人', 'https://site-b.example.com/book/3'),
    novel('读完的一本', 'https://site-a.example.com/book/4', lastReadChapterIndex: 8),
  ];

  // 章节总数：长街灯影 8 章（读到 1 = 在读）、读完的一本 8 章（读完）、其余无总数
  const totals = {
    'custom://custom_novel_1': 0,
    'https://site-a.example.com/book/2': 8,
    'https://site-b.example.com/book/3': 0,
    'https://site-a.example.com/book/4': 8,
  };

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
    expect(out.map((n) => n.title).toList(),
        ['读完的一本', '雾江渡棺', '山河故人', '长街灯影'],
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
